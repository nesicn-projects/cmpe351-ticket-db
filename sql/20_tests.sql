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
--
-- These files are UTF-8; on a Windows console psql would otherwise read them
-- in the console's own code page and mangle the Turkish names.
\encoding UTF8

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
INSERT INTO seat (section_id, row_label, seat_number)
    SELECT section_id, 'B', 1 FROM section WHERE code = 'TBAL';
-- a cinema hall with a single section, its own usher and one performance:
-- the smallest case in which an usher covers a whole hall (tests 42 and 43)
INSERT INTO hall (venue_id, name)
    SELECT venue_id, 'Test Sinema' FROM venue WHERE name = 'Test Sahne';
INSERT INTO section (hall_id, code, category_id)
    SELECT h.hall_id, 'TSCR', c.category_id
    FROM hall h, ticket_category c WHERE h.name = 'Test Sinema' AND c.code = 'TVIP';
INSERT INTO customer (full_name, email, city)
    VALUES ('Test Müşteri', 'musteri@ladin.example', 'Izmir');
INSERT INTO staff (full_name, job_title, venue_id, hired_on)
    SELECT 'Test Gişeci', 'box office clerk', venue_id, DATE '2026-01-05'
    FROM venue WHERE name = 'Test Sahne';
INSERT INTO staff (full_name, job_title, venue_id, section_id, hired_on)
    SELECT 'Test Yer Gösterici', 'usher', h.venue_id, s.section_id, DATE '2026-01-05'
    FROM hall h, section s WHERE h.name = 'Test Salon' AND s.code = 'TPAR';
INSERT INTO staff (full_name, job_title, venue_id, section_id, hired_on)
    SELECT 'Test Sinema Görevlisi', 'usher', h.venue_id, s.section_id, DATE '2026-01-05'
    FROM hall h JOIN section s ON s.hall_id = h.hall_id WHERE h.name = 'Test Sinema';
INSERT INTO performance (event_id, hall_id, starts_at, ends_at)
    SELECT e.event_id, h.hall_id, '2026-07-01 18:00+03', '2026-07-01 20:00+03'
    FROM event e, hall h WHERE e.title = 'Test Konseri' AND h.name = 'Test Sinema';
INSERT INTO usher_assignment (performance_id, section_id, usher_staff_id)
    SELECT p.performance_id, s.section_id, st.staff_id
    FROM performance p JOIN hall h ON h.hall_id = p.hall_id
         JOIN section s ON s.hall_id = h.hall_id
         JOIN staff st ON st.section_id = s.section_id
    WHERE h.name = 'Test Sinema';
INSERT INTO booking (performance_id, customer_id, clerk_staff_id, channel)
    SELECT p.performance_id, c.customer_id, st.staff_id, 'BOX_OFFICE'
    FROM performance p JOIN event e USING (event_id), hall h2, customer c, staff st
    WHERE e.title = 'Test Konseri' AND h2.name = 'Test Salon' AND p.hall_id = h2.hall_id
      AND c.full_name = 'Test Müşteri' AND st.full_name = 'Test Gişeci';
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
    VALUES ('TEST10', 10.00, DATE '2026-01-01', DATE '2099-12-31', 5),
           ('TEST20', 20.00, DATE '2026-01-01', DATE '2099-12-31', 5);
INSERT INTO promo_redemption (promo_code_id, booking_id)
    SELECT pc.promo_code_id, b.booking_id
    FROM promo_code pc, booking b JOIN customer c USING (customer_id)
    WHERE pc.code = 'TEST10' AND c.full_name = 'Test Müşteri';
INSERT INTO seat_status (performance_id, seat_id, state, booking_id)
    SELECT p.performance_id, s.seat_id, 'HELD', b.booking_id
    FROM performance p JOIN event e USING (event_id), hall h2,
         booking b JOIN customer c USING (customer_id),
         seat s JOIN section sc USING (section_id)
    WHERE e.title = 'Test Konseri' AND h2.name = 'Test Salon' AND p.hall_id = h2.hall_id
      AND c.full_name = 'Test Müşteri' AND sc.code = 'TPAR';


-- ------------------------------------------ fixtures for the procedure tests
-- A second event with two performances in Test Salon, so that a booking can
-- be moved between them (BR7), four seats of a section of their own (TBOX),
-- a price list and a seat map for both, three empty bookings, and a door
-- staff member whose login is whoever runs these tests.
INSERT INTO event (organizer_id, title, event_kind, artist_name)
    SELECT organizer_id, 'Test Turne', 'CONCERT', 'Test Grup'
    FROM organizer WHERE name = 'Test Organizatör';
INSERT INTO section (hall_id, code, category_id)
    SELECT h.hall_id, 'TBOX', c.category_id
    FROM hall h, ticket_category c WHERE h.name = 'Test Salon' AND c.code = 'TVIP';
INSERT INTO seat (section_id, row_label, seat_number)
    SELECT section_id, 'E', n FROM section, generate_series(1, 4) n WHERE code = 'TBOX';
INSERT INTO performance (event_id, hall_id, starts_at, ends_at)
    SELECT e.event_id, h.hall_id, d, d + interval '2 hours'
    FROM event e, hall h,
         unnest(ARRAY[timestamptz '2026-08-01 20:00+03', timestamptz '2026-08-02 20:00+03']) d
    WHERE e.title = 'Test Turne' AND h.name = 'Test Salon';
INSERT INTO price_list (performance_id, category_id, price)
    SELECT p.performance_id, c.category_id, 400.00
    FROM performance p JOIN event e USING (event_id), ticket_category c
    WHERE e.title = 'Test Turne' AND c.code = 'TVIP';
INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state)
    SELECT p.performance_id, s.seat_id, NULL, 'AVAILABLE'
    FROM performance p JOIN event e USING (event_id)
         JOIN section sc ON sc.hall_id = p.hall_id
         JOIN seat s ON s.section_id = sc.section_id
    WHERE e.title = 'Test Turne';
INSERT INTO booking (performance_id, customer_id, channel)
    SELECT p.performance_id, c.customer_id, 'ONLINE'
    FROM performance p JOIN event e USING (event_id), customer c,
         generate_series(1, 3)
    WHERE e.title = 'Test Turne' AND p.starts_at = '2026-08-01 20:00+03'
      AND c.full_name = 'Test Müşteri';
INSERT INTO staff (full_name, job_title, venue_id, login_name, hired_on)
    SELECT 'Test Kapı Görevlisi', 'door staff', venue_id, session_user, DATE '2026-01-05'
    FROM venue WHERE name = 'Test Sahne';

-- Every test below works on these rows and on no others, so the suite behaves
-- the same on a bare schema and on the database that build.sh has filled with
-- sample data. The temporary table disappears with the ROLLBACK.
CREATE TEMP TABLE t AS
SELECT (SELECT p.performance_id FROM performance p JOIN event e USING (event_id)
          JOIN hall h ON h.hall_id = p.hall_id
          WHERE e.title = 'Test Konseri' AND h.name = 'Test Salon')        AS perf,
       (SELECT b.booking_id FROM booking b JOIN customer c USING (customer_id)
          JOIN performance p USING (performance_id) JOIN event e USING (event_id)
          WHERE c.full_name = 'Test Müşteri' AND e.title = 'Test Konseri') AS bkg,
       (SELECT seat_id FROM seat s JOIN section sc USING (section_id)
          WHERE sc.code = 'TPAR')                                          AS seat,
       (SELECT section_id FROM section WHERE code = 'TPAR')                AS par,
       (SELECT section_id FROM section WHERE code = 'TBAL')                AS bal,
       (SELECT category_id FROM ticket_category WHERE code = 'TVIP')       AS cat,
       (SELECT customer_id FROM customer WHERE full_name = 'Test Müşteri') AS cust,
       (SELECT staff_id FROM staff WHERE full_name = 'Test Gişeci')        AS clerk,
       (SELECT staff_id FROM staff WHERE full_name = 'Test Yer Gösterici') AS usher,
       (SELECT seat_id FROM seat s JOIN section sc USING (section_id)
          WHERE sc.code = 'TBAL')                                          AS seat2,
       (SELECT hall_id FROM hall WHERE name = 'Test Salon')                AS hall,
       (SELECT hall_id FROM hall WHERE name = 'Test Sinema')               AS cinema,
       (SELECT p.performance_id FROM performance p JOIN hall h ON h.hall_id = p.hall_id
          WHERE h.name = 'Test Sinema')                                    AS cperf,
       (SELECT staff_id FROM staff WHERE full_name = 'Test Sinema Görevlisi') AS cinema_usher,
       (SELECT p.performance_id FROM performance p JOIN event e USING (event_id)
          WHERE e.title = 'Test Turne' AND p.starts_at = '2026-08-01 20:00+03') AS p1,
       (SELECT p.performance_id FROM performance p JOIN event e USING (event_id)
          WHERE e.title = 'Test Turne' AND p.starts_at = '2026-08-02 20:00+03') AS p2,
       (SELECT array_agg(s.seat_id ORDER BY s.seat_number) FROM seat s
          JOIN section sc USING (section_id) WHERE sc.code = 'TBOX')       AS e,
       (SELECT array_agg(b.booking_id ORDER BY b.booking_id) FROM booking b
          JOIN performance p USING (performance_id) JOIN event ev USING (event_id)
          WHERE ev.title = 'Test Turne')                                   AS bk;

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
    -- the booking is paid exactly its total (BR9 refuses any more)
    INSERT INTO payment (booking_id, method, amount)
        SELECT b.booking_id, 'CARD', b.total_amount
        FROM booking b WHERE b.booking_id = (SELECT bkg FROM t);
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
\echo '=== trigger tests ==='

-- A trigger reports its refusal with RAISE EXCEPTION, which carries no
-- constraint name, so these tests check the message instead. The first line of
-- each handler re-raises the test's own FAIL, which would otherwise be caught
-- here as well, because that is raised the same way.

-- 31 -------------------------------------------------------------------
DO $$
DECLARE m text;
BEGIN
    -- the seat is free, and a free seat cannot be sold without being held first
    INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state)
        SELECT perf, seat2, NULL, 'SOLD' FROM t;
    RAISE EXCEPTION 'FAIL: a seat was created straight as SOLD';
EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
    IF m LIKE 'FAIL:%' THEN RAISE; END IF;
    IF m NOT LIKE '%must start as AVAILABLE%' THEN
        RAISE EXCEPTION 'FAIL: wrong error from the seat history trigger: %', m;
    END IF;
    RAISE NOTICE 'PASS  BR1 seat history      a seat map starts every seat AVAILABLE';
END $$;

-- 32 -------------------------------------------------------------------
DO $$
DECLARE n int; r int;
BEGIN
    SELECT seats_remaining INTO r FROM performance WHERE performance_id = (SELECT perf FROM t);
    INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state)
        SELECT perf, seat2, NULL, 'AVAILABLE' FROM t;
    SELECT count(*) INTO n FROM seat_status
     WHERE performance_id = (SELECT perf FROM t) AND seat_id = (SELECT seat2 FROM t)
       AND state = 'AVAILABLE';
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL: the trigger did not create the seat_status row'; END IF;
    IF (SELECT seats_remaining FROM performance WHERE performance_id = (SELECT perf FROM t)) <> r + 1 THEN
        RAISE EXCEPTION 'FAIL: seats_remaining did not follow the history';
    END IF;
    RAISE NOTICE 'PASS  BR6 seat history      one history row builds the status and the counter';
END $$;

-- 33 -------------------------------------------------------------------
DO $$
DECLARE m text;
BEGIN
    -- the seat is AVAILABLE now, so a history row claiming it was SOLD is a lie
    INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state)
        SELECT perf, seat2, 'SOLD', 'AVAILABLE' FROM t;
    RAISE EXCEPTION 'FAIL: a history row with the wrong old state was accepted';
EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
    IF m LIKE 'FAIL:%' THEN RAISE; END IF;
    IF m NOT LIKE '%not SOLD as the history row claims%' THEN
        RAISE EXCEPTION 'FAIL: wrong error from the seat history trigger: %', m;
    END IF;
    RAISE NOTICE 'PASS  BR6 seat history      the history cannot contradict the seat map';
END $$;

-- 34 -------------------------------------------------------------------
DO $$
DECLARE m text;
BEGIN
    INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state)
        SELECT perf, seat2, 'AVAILABLE', 'SOLD' FROM t;
    RAISE EXCEPTION 'FAIL: a seat went from AVAILABLE straight to SOLD';
EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
    IF m LIKE 'FAIL:%' THEN RAISE; END IF;
    IF m NOT LIKE '%cannot go from AVAILABLE to SOLD%' THEN
        RAISE EXCEPTION 'FAIL: wrong error from the seat history trigger: %', m;
    END IF;
    RAISE NOTICE 'PASS  BR1 seat history      a seat is held before it is sold';
END $$;

-- 35 -------------------------------------------------------------------
DO $$
DECLARE m text;
BEGIN
    -- the fixture booking is still HELD, so CHECKED_IN is two steps away
    UPDATE booking SET status = 'CHECKED_IN' WHERE booking_id = (SELECT bkg FROM t);
    RAISE EXCEPTION 'FAIL: a held booking jumped straight to CHECKED_IN';
EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
    IF m LIKE 'FAIL:%' THEN RAISE; END IF;
    IF m NOT LIKE '%cannot go from HELD to CHECKED_IN%' THEN
        RAISE EXCEPTION 'FAIL: wrong error from the booking status trigger: %', m;
    END IF;
    RAISE NOTICE 'PASS  BR3 booking status    a booking is confirmed before it is checked in';
END $$;

-- 36 -------------------------------------------------------------------
DO $$
DECLARE c timestamptz;
BEGIN
    UPDATE booking SET status = 'CONFIRMED' WHERE booking_id = (SELECT bkg FROM t);
    SELECT confirmed_at INTO c FROM booking WHERE booking_id = (SELECT bkg FROM t);
    IF c IS NULL THEN RAISE EXCEPTION 'FAIL: confirmed_at was not filled in'; END IF;
    RAISE NOTICE 'PASS  BR3 booking status    HELD to CONFIRMED is allowed and stamps the time';
END $$;

-- 37 -------------------------------------------------------------------
DO $$
DECLARE p ticket.money_try; total ticket.money_try;
BEGIN
    -- no price is given, so the trigger must take it from the price list
    INSERT INTO booking_line (booking_id, line_no, seat_id)
        SELECT bkg, 3, seat2 FROM t;
    SELECT unit_price INTO p FROM booking_line
     WHERE booking_id = (SELECT bkg FROM t) AND line_no = 3;
    IF p <> 750.00 THEN
        RAISE EXCEPTION 'FAIL: the line was priced % instead of the list price 750.00', p;
    END IF;
    SELECT total_amount INTO total FROM booking WHERE booking_id = (SELECT bkg FROM t);
    -- two tickets at 750.00, less the 10 % of TEST10, plus 10.00 fee each,
    -- plus 20 % VAT: (1500 - 150 + 20) * 1.20 = 1644.00
    IF total <> 1644.00 THEN
        RAISE EXCEPTION 'FAIL: the booking total came out as % instead of 1644.00', total;
    END IF;
    RAISE NOTICE 'PASS  BR4 BR9 booking line  the trigger prices the line and totals the booking';
END $$;

-- 38 -------------------------------------------------------------------
DO $$
DECLARE n int; v jsonb;
BEGIN
    UPDATE price_list SET price = 900.00
     WHERE performance_id = (SELECT perf FROM t) AND category_id = (SELECT cat FROM t);
    SELECT count(*) INTO n FROM audit_log WHERE table_name = 'price_list';
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL: the price change was not audited'; END IF;
    SELECT new_value INTO v FROM audit_log WHERE table_name = 'price_list';
    IF v ->> 'price' <> '900.00' THEN
        RAISE EXCEPTION 'FAIL: the audit row recorded % as the new price', v ->> 'price';
    END IF;
    RAISE NOTICE 'PASS  BR11 audit trigger    a price change is written to the audit log';
END $$;

-- 39 -------------------------------------------------------------------
DO $$
DECLARE v jsonb;
BEGIN
    UPDATE organizer SET commission_rate = 12.50 WHERE name = 'Test Organizatör';
    SELECT old_value INTO v FROM audit_log WHERE table_name = 'organizer';
    IF v IS NULL THEN RAISE EXCEPTION 'FAIL: the contract change was not audited'; END IF;
    IF v ->> 'commission_rate' <> '10.00' THEN
        RAISE EXCEPTION 'FAIL: the audit row recorded % as the old rate', v ->> 'commission_rate';
    END IF;
    RAISE NOTICE 'PASS  BR11 audit trigger    a contract change keeps the old value';
END $$;

\echo ''
\echo '=== query result tests: empty and single-match data sets ==='

-- A query that is allowed to come back empty needs checking twice: once on
-- data where nothing matches, and once on data where exactly one row does, so
-- that the key it returns is the right one. A query that returns nothing
-- because it is broken looks exactly like a query that returns nothing because
-- the data is clean, and only the second data set tells them apart.
--
-- The two queries below are copied from sql/10_queries.sql; if one is changed
-- there, change it here too.

-- 40 -------------------------------------------------------------------
DO $$
DECLARE n int;
BEGIN
    -- query 8 on correct data: the empty set
    SELECT count(*) INTO n FROM (
        SELECT b.booking_id
        FROM booking b
        JOIN (SELECT booking_id, count(*) AS tickets, sum(unit_price) AS net
              FROM booking_line GROUP BY booking_id) l USING (booking_id)
        LEFT JOIN promo_redemption r USING (booking_id)
        LEFT JOIN promo_code pc      USING (promo_code_id)
        WHERE b.total_amount <> round(round(l.net
                        - round(l.net * coalesce(pc.discount_pct, 0) / 100, 2)
                        + 10.00 * l.tickets, 2) * 1.20, 2)
    ) q;
    IF n <> 0 THEN
        RAISE EXCEPTION 'FAIL: query 8 found % disagreeing bookings on correct data', n;
    END IF;
    RAISE NOTICE 'PASS  query 8 empty set     clean data makes the consistency check find nothing';
END $$;

-- 41 -------------------------------------------------------------------
DO $$
DECLARE target int; n int; k int; stored ticket.money_try;
BEGIN
    SELECT bkg INTO target FROM t;
    -- break exactly one booking by one kuruş
    UPDATE booking SET total_amount = total_amount + 0.01 WHERE booking_id = target;

    SELECT count(*), min(booking_id), min(stored_total) INTO n, k, stored FROM (
        SELECT b.booking_id,
               b.total_amount AS stored_total
        FROM booking b
        JOIN (SELECT booking_id, count(*) AS tickets, sum(unit_price) AS net
              FROM booking_line GROUP BY booking_id) l USING (booking_id)
        LEFT JOIN promo_redemption r USING (booking_id)
        LEFT JOIN promo_code pc      USING (promo_code_id)
        WHERE b.total_amount <> round(round(l.net
                        - round(l.net * coalesce(pc.discount_pct, 0) / 100, 2)
                        + 10.00 * l.tickets, 2) * 1.20, 2)
    ) q;

    IF n <> 1 THEN
        RAISE EXCEPTION 'FAIL: one broken booking produced % rows, not 1', n;
    END IF;
    IF k <> target THEN
        RAISE EXCEPTION 'FAIL: query 8 returned booking % instead of %', k, target;
    END IF;
    IF stored <> 1644.01 THEN
        RAISE EXCEPTION 'FAIL: the row carries % as the stored total, not 1644.01', stored;
    END IF;

    UPDATE booking SET total_amount = total_amount - 0.01 WHERE booking_id = target;
    RAISE NOTICE 'PASS  query 8 single match  the one broken booking comes back by its own key';
END $$;

-- 42 -------------------------------------------------------------------
DO $$
DECLARE n int; kh int; ks int;
BEGIN
    -- The test's cinema hall has one section and one usher, who is assigned to
    -- it: the smallest data set in which the division has exactly one answer.
    SELECT count(*), min(hall_id), min(staff_id) INTO n, kh, ks FROM (
        SELECT h.hall_id, s.staff_id
        FROM hall h CROSS JOIN staff s
        WHERE h.hall_id = (SELECT cinema FROM t)
          AND s.job_title = 'usher'
          AND NOT EXISTS (
              SELECT 1 FROM section sc
              WHERE sc.hall_id = h.hall_id
                AND NOT EXISTS (SELECT 1 FROM usher_assignment ua
                                WHERE ua.section_id = sc.section_id
                                  AND ua.usher_staff_id = s.staff_id))
    ) q;

    IF n <> 1 THEN
        RAISE EXCEPTION 'FAIL: the division returned % rows, not 1', n;
    END IF;
    IF kh <> (SELECT cinema FROM t) OR ks <> (SELECT cinema_usher FROM t) THEN
        RAISE EXCEPTION 'FAIL: the division returned hall %, usher % instead of hall %, usher %',
            kh, ks, (SELECT cinema FROM t), (SELECT cinema_usher FROM t);
    END IF;
    RAISE NOTICE 'PASS  query 14 single match the one usher who covers a whole hall, by key';
END $$;

-- 43 -------------------------------------------------------------------
DO $$
DECLARE n int;
BEGIN
    -- take that one assignment away and the same query must find nobody
    DELETE FROM usher_assignment ua
    USING section sc
    WHERE sc.section_id = ua.section_id AND sc.hall_id = (SELECT cinema FROM t);

    SELECT count(*) INTO n FROM (
        SELECT h.hall_id, s.staff_id
        FROM hall h CROSS JOIN staff s
        WHERE h.hall_id = (SELECT cinema FROM t)
          AND s.job_title = 'usher'
          AND NOT EXISTS (
              SELECT 1 FROM section sc
              WHERE sc.hall_id = h.hall_id
                AND NOT EXISTS (SELECT 1 FROM usher_assignment ua
                                WHERE ua.section_id = sc.section_id
                                  AND ua.usher_staff_id = s.staff_id))
    ) q;

    IF n <> 0 THEN
        RAISE EXCEPTION 'FAIL: the division still returned % rows with no assignment left', n;
    END IF;
    RAISE NOTICE 'PASS  query 14 empty set    no assignment, no usher covers the hall';
END $$;

-- 44 -------------------------------------------------------------------
DO $$
DECLARE n int;
BEGIN
    -- The third data set, and the one that makes the division a real test:
    -- 'Test Salon' has two sections and the test usher was assigned to one of
    -- them in test 27. Covering some of a hall is not covering the hall, so
    -- this must stay empty. Without this case the query could be written as
    -- "covers any section of the hall" and the other two tests would not
    -- notice, because the cinema hall has only one section.
    SELECT count(*) INTO n FROM (
        SELECT h.hall_id, s.staff_id
        FROM hall h CROSS JOIN staff s
        WHERE h.hall_id = (SELECT hall FROM t)
          AND s.job_title = 'usher'
          AND NOT EXISTS (
              SELECT 1 FROM section sc
              WHERE sc.hall_id = h.hall_id
                AND NOT EXISTS (SELECT 1 FROM usher_assignment ua
                                WHERE ua.section_id = sc.section_id
                                  AND ua.usher_staff_id = s.staff_id))
    ) q;

    IF n <> 0 THEN
        RAISE EXCEPTION 'FAIL: % usher(s) counted as covering a hall they only half cover', n;
    END IF;
    RAISE NOTICE 'PASS  query 14 partial      covering some sections is not covering the hall';
END $$;

\echo ''
\echo '=== a two-line booking where one line changes: total, seat and audit together ==='

-- 45 -------------------------------------------------------------------
DO $$
DECLARE b int; c1 int; c2 int; total ticket.money_try;
BEGIN
    -- Build a two-ticket booking the way the system does it: the seats move
    -- only through history rows, the lines go in without a price, and the
    -- triggers price them and total the booking. The cinema performance of the
    -- fixtures has no seats yet, so this booking is the only thing on it.
    INSERT INTO seat (section_id, row_label, seat_number)
        SELECT section_id, 'C', n FROM section, generate_series(1, 2) n WHERE code = 'TSCR';
    SELECT seat_id INTO c1 FROM seat s JOIN section sc USING (section_id)
     WHERE sc.code = 'TSCR' AND s.row_label = 'C' AND s.seat_number = 1;
    SELECT seat_id INTO c2 FROM seat s JOIN section sc USING (section_id)
     WHERE sc.code = 'TSCR' AND s.row_label = 'C' AND s.seat_number = 2;

    INSERT INTO price_list (performance_id, category_id, price)
        SELECT cperf, cat, 500.00 FROM t;
    INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state)
        SELECT cperf, c, NULL, 'AVAILABLE' FROM t, unnest(ARRAY[c1, c2]) c;

    INSERT INTO booking (performance_id, customer_id, channel)
        SELECT cperf, cust, 'ONLINE' FROM t RETURNING booking_id INTO b;
    INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state, booking_id)
        SELECT cperf, c, 'AVAILABLE', 'HELD', b FROM t, unnest(ARRAY[c1, c2]) c;
    INSERT INTO booking_line (booking_id, line_no, seat_id) VALUES (b, 1, c1), (b, 2, c2);
    UPDATE booking SET status = 'CONFIRMED' WHERE booking_id = b;
    INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state, booking_id)
        SELECT cperf, c, 'HELD', 'SOLD', b FROM t, unnest(ARRAY[c1, c2]) c;

    SELECT total_amount INTO total FROM booking WHERE booking_id = b;
    -- two tickets at 500.00, no promo: (1000 + 20 fee) * 1.20
    IF total <> 1224.00 THEN
        RAISE EXCEPTION 'FAIL: the two-line total is %, not 1224.00', total;
    END IF;
    IF (SELECT count(*) FROM seat_status WHERE performance_id = (SELECT cperf FROM t)
          AND state = 'SOLD' AND booking_id = b) <> 2 THEN
        RAISE EXCEPTION 'FAIL: the two seats are not both SOLD to booking %', b;
    END IF;
    IF (SELECT seats_remaining FROM performance WHERE performance_id = (SELECT cperf FROM t)) <> 0 THEN
        RAISE EXCEPTION 'FAIL: seats_remaining is not 0 with both seats sold';
    END IF;
    RAISE NOTICE 'PASS  two-line booking      both seats SOLD, lines priced, total 1224.00';
END $$;

-- 46 -------------------------------------------------------------------
DO $$
DECLARE b int; c1 int; c2 int; total ticket.money_try; line1 ticket.money_try;
        audit_before int; n int; ov jsonb; nv jsonb; key text;
BEGIN
    SELECT booking_id INTO b FROM booking WHERE performance_id = (SELECT cperf FROM t);
    SELECT seat_id INTO c1 FROM booking_line WHERE booking_id = b AND line_no = 1;
    SELECT seat_id INTO c2 FROM booking_line WHERE booking_id = b AND line_no = 2;
    SELECT count(*) INTO audit_before FROM audit_log;
    key := 'performance ' || (SELECT cperf FROM t) || ', category ' || (SELECT cat FROM t);

    -- the price list moves first, so that the audit trigger has something to
    -- record and the recomputed total can prove it still uses the old price
    UPDATE price_list SET price = 650.00
     WHERE performance_id = (SELECT cperf FROM t) AND category_id = (SELECT cat FROM t);

    -- now one of the two tickets changes: it is released. Its seat goes back
    -- through the history, and the line leaves the booking.
    INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state)
        SELECT cperf, c2, 'SOLD', 'AVAILABLE' FROM t;
    DELETE FROM booking_line WHERE booking_id = b AND line_no = 2;

    -- the total: one ticket left, still at the 500.00 it was bought for (BR4),
    -- plus its fee and VAT: (500 + 10) * 1.20
    SELECT total_amount INTO total FROM booking WHERE booking_id = b;
    SELECT unit_price INTO line1 FROM booking_line WHERE booking_id = b AND line_no = 1;
    IF total <> 612.00 THEN
        RAISE EXCEPTION 'FAIL: after one line left, the total is % instead of 612.00', total;
    END IF;
    IF line1 <> 500.00 THEN
        RAISE EXCEPTION 'FAIL: the remaining line now costs % - the price change reached it', line1;
    END IF;

    -- the seats: the released one is free, the other is untouched
    IF NOT EXISTS (SELECT 1 FROM seat_status WHERE performance_id = (SELECT cperf FROM t)
                     AND seat_id = c2 AND state = 'AVAILABLE' AND booking_id IS NULL) THEN
        RAISE EXCEPTION 'FAIL: the released seat is not AVAILABLE';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM seat_status WHERE performance_id = (SELECT cperf FROM t)
                     AND seat_id = c1 AND state = 'SOLD' AND booking_id = b) THEN
        RAISE EXCEPTION 'FAIL: the other seat lost its sale';
    END IF;
    IF (SELECT seats_remaining FROM performance WHERE performance_id = (SELECT cperf FROM t)) <> 1 THEN
        RAISE EXCEPTION 'FAIL: seats_remaining did not go back up to 1';
    END IF;

    -- the audit log: exactly one new row, the price change, with both values.
    -- Releasing a ticket is not a price-list or contract change, so BR11 does
    -- not audit it, and it must not have added a row of its own.
    SELECT count(*) INTO n FROM audit_log;
    IF n <> audit_before + 1 THEN
        RAISE EXCEPTION 'FAIL: the audit log grew by % rows, not 1', n - audit_before;
    END IF;
    SELECT old_value, new_value INTO ov, nv FROM audit_log WHERE row_key = key;
    IF ov ->> 'price' <> '500.00' OR nv ->> 'price' <> '650.00' THEN
        RAISE EXCEPTION 'FAIL: the audit row says % -> %', ov ->> 'price', nv ->> 'price';
    END IF;
    RAISE NOTICE 'PASS  one line changes      total 612.00, seat freed, other seat sold, one audit row';
END $$;

-- 47 -------------------------------------------------------------------
DO $$
DECLARE total ticket.money_try;
BEGIN
    -- The fixture booking still has its two 750.00 tickets and the 10 % code
    -- TEST10, so its total is 1644.00 (test 37). Taking the code back must put
    -- the discount back into the total: (1500 + 20) * 1.20.
    DELETE FROM promo_redemption WHERE booking_id = (SELECT bkg FROM t);
    SELECT total_amount INTO total FROM booking WHERE booking_id = (SELECT bkg FROM t);
    IF total <> 1824.00 THEN
        RAISE EXCEPTION 'FAIL: with the promo code gone the total is % instead of 1824.00', total;
    END IF;
    RAISE NOTICE 'PASS  BR9 promo removed      the total loses the discount with the code';
END $$;

\echo ''
\echo '=== functions and procedures ==='

-- The procedure tests share one story on the Test Turne fixtures: booking A
-- holds two seats, is confirmed, is moved to the other performance and is
-- checked in; bookings B and C are the ones that get refused on the way.
-- In the comments below, E1..E4 are the four TBOX seats, P1 and P2 the two
-- performances.

-- 48 -------------------------------------------------------------------
DO $$
DECLARE n int; free int; priced int;
BEGIN
    SELECT count(*),
           count(*) FILTER (WHERE status = 'AVAILABLE'),
           count(*) FILTER (WHERE price = 400.00)
      INTO n, free, priced
      FROM seat_map((SELECT p1 FROM t));
    IF n <> 6 OR free <> 6 OR priced <> 6 THEN
        RAISE EXCEPTION 'FAIL: seat_map gave % rows, % free, % at 400.00 instead of 6, 6, 6',
            n, free, priced;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM seat_map((SELECT p1 FROM t))
                   WHERE label = 'TBOX-E1' AND section = 'TBOX' AND category = 'TVIP') THEN
        RAISE EXCEPTION 'FAIL: seat_map does not list TBOX-E1 with its section and category';
    END IF;
    RAISE NOTICE 'PASS  seat_map               one row per seat: label, section, category, price, status';
END $$;

-- 49 -------------------------------------------------------------------
DO $$ BEGIN
    IF promo_uses_left((SELECT promo_code_id FROM promo_code WHERE code = 'TEST20')) <> 5 THEN
        RAISE EXCEPTION 'FAIL: the unused code TEST20 should have all 5 redemptions left';
    END IF;
    RAISE NOTICE 'PASS  promo_uses_left        an unused code has all its redemptions left';
END $$;

-- 50 -------------------------------------------------------------------
DO $$
DECLARE m text;
BEGIN
    INSERT INTO promo_code (code, discount_pct, valid_from, valid_to, max_redemptions)
        VALUES ('TESTMAX1', 5.00, DATE '2026-01-01', DATE '2099-12-31', 1);
    INSERT INTO promo_redemption (promo_code_id, booking_id)
        SELECT promo_code_id, (SELECT bk[2] FROM t) FROM promo_code WHERE code = 'TESTMAX1';
    IF promo_uses_left((SELECT promo_code_id FROM promo_code WHERE code = 'TESTMAX1')) <> 0 THEN
        RAISE EXCEPTION 'FAIL: one redemption did not use up a code with a maximum of 1';
    END IF;
    INSERT INTO promo_redemption (promo_code_id, booking_id)
        SELECT promo_code_id, (SELECT bk[3] FROM t) FROM promo_code WHERE code = 'TESTMAX1';
    RAISE EXCEPTION 'FAIL: a used-up promo code was redeemed again';
EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
    IF m LIKE 'FAIL:%' THEN RAISE; END IF;
    IF m NOT LIKE '%TESTMAX1 is used up%' THEN
        RAISE EXCEPTION 'FAIL: wrong error from the promo trigger: %', m;
    END IF;
    RAISE NOTICE 'PASS  BR5 max_redemptions    a used-up code cannot be redeemed again';
END $$;

-- 51 -------------------------------------------------------------------
DO $$
DECLARE m text;
BEGIN
    INSERT INTO promo_code (code, discount_pct, valid_from, valid_to, max_redemptions)
        VALUES ('TESTOLD', 5.00, DATE '2020-01-01', DATE '2020-12-31', 10);
    INSERT INTO promo_redemption (promo_code_id, booking_id)
        SELECT promo_code_id, (SELECT bk[3] FROM t) FROM promo_code WHERE code = 'TESTOLD';
    RAISE EXCEPTION 'FAIL: a promo code was redeemed outside its validity period';
EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
    IF m LIKE 'FAIL:%' THEN RAISE; END IF;
    IF m NOT LIKE '%TESTOLD is valid from 2020-01-01 to 2020-12-31%' THEN
        RAISE EXCEPTION 'FAIL: wrong error from the promo trigger: %', m;
    END IF;
    RAISE NOTICE 'PASS  BR5 validity period    a code cannot be redeemed outside its period';
END $$;

-- 52 -------------------------------------------------------------------
DO $$
DECLARE a int; seats int[]; total ticket.money_try;
BEGIN
    SELECT bk[1], ARRAY[e[1], e[2]] INTO a, seats FROM t;
    CALL hold_seats(a, seats);

    IF (SELECT count(*) FROM booking_line WHERE booking_id = a AND unit_price = 400.00) <> 2 THEN
        RAISE EXCEPTION 'FAIL: hold_seats did not add two lines at the list price';
    END IF;
    IF (SELECT count(*) FROM seat_status WHERE performance_id = (SELECT p1 FROM t)
          AND state = 'HELD' AND booking_id = a) <> 2 THEN
        RAISE EXCEPTION 'FAIL: the two seats are not HELD by booking %', a;
    END IF;
    IF (SELECT seats_remaining FROM performance WHERE performance_id = (SELECT p1 FROM t)) <> 4 THEN
        RAISE EXCEPTION 'FAIL: seats_remaining did not drop from 6 to 4';
    END IF;
    SELECT total_amount INTO total FROM booking WHERE booking_id = a;
    IF total <> 984.00 THEN
        RAISE EXCEPTION 'FAIL: the total is %, not (800 + 20) * 1.20 = 984.00', total;
    END IF;
    RAISE NOTICE 'PASS  hold_seats             two seats HELD, two lines priced, total 984.00';
END $$;

-- 53 -------------------------------------------------------------------
DO $$
DECLARE a int;
BEGIN
    SELECT bk[1] INTO a FROM t;
    CALL confirm_booking(a);
    IF (SELECT status FROM booking WHERE booking_id = a) <> 'CONFIRMED'
       OR (SELECT confirmed_at FROM booking WHERE booking_id = a) IS NULL THEN
        RAISE EXCEPTION 'FAIL: booking % is not CONFIRMED with a confirmation time', a;
    END IF;
    IF (SELECT count(*) FROM seat_status WHERE performance_id = (SELECT p1 FROM t)
          AND state = 'SOLD' AND booking_id = a) <> 2 THEN
        RAISE EXCEPTION 'FAIL: confirming did not turn both seats SOLD';
    END IF;
    RAISE NOTICE 'PASS  confirm_booking        HELD becomes CONFIRMED, both seats SOLD';
END $$;

-- 54 -------------------------------------------------------------------
DO $$
DECLARE m text; b int; seats int[];
BEGIN
    -- E1 is SOLD to booking A now; booking B tries to hold it
    SELECT bk[2], ARRAY[e[1]] INTO b, seats FROM t;
    CALL hold_seats(b, seats);
    RAISE EXCEPTION 'FAIL: a sold seat was held for another booking';
EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
    IF m LIKE 'FAIL:%' THEN RAISE; END IF;
    IF m NOT LIKE 'seat TBOX-E1 of performance % is SOLD to booking %, cannot hold it for booking %' THEN
        RAISE EXCEPTION 'FAIL: wrong error from hold_seats: %', m;
    END IF;
    RAISE NOTICE 'PASS  BR1 hold_seats         "%"', m;
END $$;

-- 55 -------------------------------------------------------------------
DO $$
DECLARE b int; seats int[]; before int; failed boolean := false;
BEGIN
    -- Atomicity. Booking B asks for E3 (free) and then E1 (sold): the
    -- procedure holds E3 and fails on E1. The inner block plays the part of
    -- the failed CALL statement, which PostgreSQL undoes completely; since
    -- hold_seats neither commits half-way nor catches its own errors, nothing
    -- of the first seat may survive.
    SELECT bk[2], ARRAY[e[3], e[1]] INTO b, seats FROM t;
    SELECT seats_remaining INTO before FROM performance WHERE performance_id = (SELECT p1 FROM t);
    BEGIN
        CALL hold_seats(b, seats);
    EXCEPTION WHEN raise_exception THEN
        failed := true;
    END;
    IF NOT failed THEN
        RAISE EXCEPTION 'FAIL: holding a sold seat went through';
    END IF;
    IF (SELECT state FROM seat_status WHERE performance_id = (SELECT p1 FROM t)
          AND seat_id = (SELECT e[3] FROM t)) <> 'AVAILABLE' THEN
        RAISE EXCEPTION 'FAIL: the first seat stayed HELD after the call failed';
    END IF;
    IF EXISTS (SELECT 1 FROM booking_line WHERE booking_id = b) THEN
        RAISE EXCEPTION 'FAIL: a line of the failed hold was left behind';
    END IF;
    IF (SELECT seats_remaining FROM performance WHERE performance_id = (SELECT p1 FROM t)) <> before THEN
        RAISE EXCEPTION 'FAIL: seats_remaining changed although the call failed';
    END IF;
    RAISE NOTICE 'PASS  hold_seats atomic      failing on the 2nd seat leaves the 1st untouched';
END $$;

-- 56 -------------------------------------------------------------------
DO $$
DECLARE c int; seats int[]; m text;
BEGIN
    -- booking C holds E4, and its hold is then dated 11 minutes back
    SELECT bk[3], ARRAY[e[4]] INTO c, seats FROM t;
    CALL hold_seats(c, seats);
    UPDATE booking SET held_at = now() - interval '11 minutes' WHERE booking_id = c;
    BEGIN
        CALL confirm_booking(c);
        RAISE EXCEPTION 'FAIL: a hold older than 10 minutes was confirmed';
    EXCEPTION WHEN raise_exception THEN
        GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
        IF m LIKE 'FAIL:%' THEN RAISE; END IF;
        IF m NOT LIKE '%the hold has expired%' THEN
            RAISE EXCEPTION 'FAIL: wrong error from confirm_booking: %', m;
        END IF;
    END;
    RAISE NOTICE 'PASS  BR2 confirm_booking    a hold older than 10 minutes cannot be confirmed';
END $$;

-- 57 -------------------------------------------------------------------
DO $$
DECLARE a int; to_perf int; seats int[]; total ticket.money_try;
BEGIN
    -- BR7: booking A moves from P1 to P2, keeping E1 and E2 there
    SELECT bk[1], p2, ARRAY[e[1], e[2]] INTO a, to_perf, seats FROM t;
    CALL move_booking(a, to_perf, seats);

    IF (SELECT performance_id FROM booking WHERE booking_id = a) <> (SELECT p2 FROM t) THEN
        RAISE EXCEPTION 'FAIL: the booking still points at the old performance';
    END IF;
    IF (SELECT count(*) FROM seat_status WHERE performance_id = (SELECT p2 FROM t)
          AND state = 'SOLD' AND booking_id = a) <> 2 THEN
        RAISE EXCEPTION 'FAIL: the new seats are not both SOLD to booking %', a;
    END IF;
    IF (SELECT count(*) FROM seat_status WHERE performance_id = (SELECT p1 FROM t)
          AND seat_id = ANY (seats) AND state = 'AVAILABLE') <> 2 THEN
        RAISE EXCEPTION 'FAIL: the old seats did not go back on sale';
    END IF;
    SELECT total_amount INTO total FROM booking WHERE booking_id = a;
    IF total <> 984.00
       OR (SELECT count(*) FROM booking_line WHERE booking_id = a AND unit_price = 400.00) <> 2 THEN
        RAISE EXCEPTION 'FAIL: moving changed the prices or the total (now %)', total;
    END IF;
    RAISE NOTICE 'PASS  BR7 move_booking       new seats SOLD, old seats free, prices unchanged';
END $$;

-- 58 -------------------------------------------------------------------
DO $$
DECLARE a int; to_perf int; seats int[]; m text; failed boolean := false;
BEGIN
    -- Atomicity again, in the middle of a move. Booking A goes back to P1:
    -- ticket 1 to E1, which is free there, ticket 2 to E4, which booking C
    -- is holding. The procedure moves ticket 1 and fails on ticket 2.
    SELECT bk[1], p1, ARRAY[e[1], e[4]] INTO a, to_perf, seats FROM t;
    BEGIN
        CALL move_booking(a, to_perf, seats);
    EXCEPTION WHEN raise_exception THEN
        GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
        failed := true;
    END;
    IF NOT failed THEN
        RAISE EXCEPTION 'FAIL: a move onto a held seat went through';
    END IF;
    IF m NOT LIKE 'seat TBOX-E4 of performance % is HELD to booking %, cannot move ticket 2 of booking %' THEN
        RAISE EXCEPTION 'FAIL: wrong error from move_booking: %', m;
    END IF;
    IF (SELECT performance_id FROM booking WHERE booking_id = a) <> (SELECT p2 FROM t) THEN
        RAISE EXCEPTION 'FAIL: the failed move left the booking on another performance';
    END IF;
    IF (SELECT count(*) FROM seat_status WHERE performance_id = (SELECT p2 FROM t)
          AND state = 'SOLD' AND booking_id = a) <> 2 THEN
        RAISE EXCEPTION 'FAIL: the failed move released a seat of booking %', a;
    END IF;
    IF (SELECT state FROM seat_status WHERE performance_id = (SELECT p1 FROM t)
          AND seat_id = (SELECT e[1] FROM t)) <> 'AVAILABLE' THEN
        RAISE EXCEPTION 'FAIL: the seat of ticket 1 stayed taken after the move failed';
    END IF;
    RAISE NOTICE 'PASS  move_booking atomic    failing on ticket 2 leaves ticket 1 where it was';
END $$;

-- 59 -------------------------------------------------------------------
DO $$
DECLARE a int;
BEGIN
    SELECT bk[1] INTO a FROM t;
    CALL check_in_ticket(a, 1, 'A');
    IF NOT EXISTS (SELECT 1 FROM check_in ci JOIN staff s ON s.staff_id = ci.door_staff_id
                   WHERE ci.booking_id = a AND ci.line_no = 1
                     AND s.full_name = 'Test Kapı Görevlisi') THEN
        RAISE EXCEPTION 'FAIL: no check-in by the door staff who ran it';
    END IF;
    IF (SELECT status FROM booking WHERE booking_id = a) <> 'CHECKED_IN' THEN
        RAISE EXCEPTION 'FAIL: the first check-in did not move the booking to CHECKED_IN';
    END IF;
    RAISE NOTICE 'PASS  BR3 check_in_ticket    the ticket is in, the booking is CHECKED_IN';
END $$;

-- 60 -------------------------------------------------------------------
DO $$
DECLARE m text; a int;
BEGIN
    -- the same ticket at another gate: the nested block of the procedure
    -- turns the primary-key violation into the message below
    SELECT bk[1] INTO a FROM t;
    CALL check_in_ticket(a, 1, 'B');
    RAISE EXCEPTION 'FAIL: the same ticket was checked in twice';
EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
    IF m LIKE 'FAIL:%' THEN RAISE; END IF;
    IF m NOT LIKE 'ticket 1 of booking % was already checked in at % at gate A' THEN
        RAISE EXCEPTION 'FAIL: wrong error from check_in_ticket: %', m;
    END IF;
    RAISE NOTICE 'PASS  BR3 check_in_ticket    "%"', m;
END $$;

\echo ''
\echo '=== one booking: a line leaves, then the promo code leaves ==='

-- 61 -------------------------------------------------------------------
DO $$
DECLARE b int; x record; stored ticket.money_try;
BEGIN
    -- Three tickets at 750 + 500 + 250 with TEST20, the 20 % code. Only the
    -- money matters here, so the lines go in directly, without seat holds.
    INSERT INTO booking (performance_id, customer_id, channel)
        SELECT p1, cust, 'ONLINE' FROM t RETURNING booking_id INTO b;
    INSERT INTO booking_line (booking_id, line_no, seat_id, unit_price)
        SELECT b, n, e[n], (ARRAY[750.00, 500.00, 250.00])[n]
        FROM t, generate_series(1, 3) n;
    INSERT INTO promo_redemption (promo_code_id, booking_id)
        SELECT promo_code_id, b FROM promo_code WHERE code = 'TEST20';

    -- step 0: subtotal 1500, discount 20 % = 300, fee 30,
    --         VAT 20 % of 1230 = 246, total 1476
    SELECT * INTO x FROM booking_amounts(b);
    SELECT total_amount INTO stored FROM booking WHERE booking_id = b;
    IF x.subtotal <> 1500.00 THEN RAISE EXCEPTION 'FAIL: step 0 subtotal is %, not 1500.00', x.subtotal; END IF;
    IF x.discount <>  300.00 THEN RAISE EXCEPTION 'FAIL: step 0 discount is %, not 300.00', x.discount; END IF;
    IF x.total    <> 1476.00 THEN RAISE EXCEPTION 'FAIL: step 0 total is %, not 1476.00', x.total; END IF;
    IF stored     <> 1476.00 THEN RAISE EXCEPTION 'FAIL: step 0 stored total is %, not 1476.00', stored; END IF;

    -- step 1: the 500.00 ticket leaves. The discount is 20 % of what is left:
    --         subtotal 1000, discount 200, fee 20, VAT 164, total 984
    DELETE FROM booking_line WHERE booking_id = b AND line_no = 2;
    SELECT * INTO x FROM booking_amounts(b);
    SELECT total_amount INTO stored FROM booking WHERE booking_id = b;
    IF x.subtotal <> 1000.00 THEN RAISE EXCEPTION 'FAIL: step 1 subtotal is %, not 1000.00', x.subtotal; END IF;
    IF x.discount <>  200.00 THEN RAISE EXCEPTION 'FAIL: step 1 discount is %, not 200.00', x.discount; END IF;
    IF x.total    <>  984.00 THEN RAISE EXCEPTION 'FAIL: step 1 total is %, not 984.00', x.total; END IF;
    IF stored     <>  984.00 THEN RAISE EXCEPTION 'FAIL: step 1 stored total is %, not 984.00', stored; END IF;

    -- step 2: the promo code leaves. Same lines, no discount any more:
    --         subtotal 1000, discount 0, fee 20, VAT 204, total 1224
    DELETE FROM promo_redemption WHERE booking_id = b;
    SELECT * INTO x FROM booking_amounts(b);
    SELECT total_amount INTO stored FROM booking WHERE booking_id = b;
    IF x.subtotal <> 1000.00 THEN RAISE EXCEPTION 'FAIL: step 2 subtotal is %, not 1000.00', x.subtotal; END IF;
    IF x.discount <>    0.00 THEN RAISE EXCEPTION 'FAIL: step 2 discount is %, not 0.00', x.discount; END IF;
    IF x.total    <> 1224.00 THEN RAISE EXCEPTION 'FAIL: step 2 total is %, not 1224.00', x.total; END IF;
    IF stored     <> 1224.00 THEN RAISE EXCEPTION 'FAIL: step 2 stored total is %, not 1224.00', stored; END IF;

    RAISE NOTICE 'PASS  BR9 line, then promo   1476.00 -> 984.00 -> 1224.00, every amount checked';
END $$;

\echo ''
\echo '=== payments and refunds ==='

-- 62 -------------------------------------------------------------------
DO $$
DECLARE b int; m text;
BEGIN
    -- one ticket at 500.00: total (500 + 10) * 1.20 = 612.00
    INSERT INTO booking (performance_id, customer_id, channel)
        SELECT p1, cust, 'ONLINE' FROM t RETURNING booking_id INTO b;
    INSERT INTO booking_line (booking_id, line_no, seat_id, unit_price)
        SELECT b, 1, e[1], 500.00 FROM t;
    INSERT INTO payment (booking_id, method, amount) VALUES (b, 'CARD', 600.00);
    BEGIN
        -- one kurus more than is left to pay
        INSERT INTO payment (booking_id, method, amount) VALUES (b, 'CASH', 12.01);
        RAISE EXCEPTION 'FAIL: the payments went over the booking total';
    EXCEPTION WHEN raise_exception THEN
        GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
        IF m LIKE 'FAIL:%' THEN RAISE; END IF;
        IF m NOT LIKE '%would exceed the total' THEN
            RAISE EXCEPTION 'FAIL: wrong error from the payment trigger: %', m;
        END IF;
    END;
    -- exactly what is left is still accepted
    INSERT INTO payment (booking_id, method, amount) VALUES (b, 'CASH', 12.00);
    RAISE NOTICE 'PASS  BR9 payments           paid up to the total, not one kurus more';
END $$;

-- 63 -------------------------------------------------------------------
DO $$
DECLARE b int; p int; m text;
BEGIN
    -- the same kind of booking, paid in full, then refunded in two parts
    INSERT INTO booking (performance_id, customer_id, channel)
        SELECT p1, cust, 'ONLINE' FROM t RETURNING booking_id INTO b;
    INSERT INTO booking_line (booking_id, line_no, seat_id, unit_price)
        SELECT b, 1, e[1], 500.00 FROM t;
    INSERT INTO payment (booking_id, method, amount)
        VALUES (b, 'CARD', 612.00) RETURNING payment_id INTO p;
    INSERT INTO refund (payment_id, amount) VALUES (p, 400.00);
    BEGIN
        INSERT INTO refund (payment_id, amount) VALUES (p, 212.01);
        RAISE EXCEPTION 'FAIL: the refunds went over what was paid';
    EXCEPTION WHEN raise_exception THEN
        GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
        IF m LIKE 'FAIL:%' THEN RAISE; END IF;
        IF m NOT LIKE '%would exceed what was paid' THEN
            RAISE EXCEPTION 'FAIL: wrong error from the refund trigger: %', m;
        END IF;
    END;
    INSERT INTO refund (payment_id, amount) VALUES (p, 212.00);
    RAISE NOTICE 'PASS  BR8 refunds            refunded in parts, never more than was paid';
END $$;

\echo ''
\echo '=== BR3: an expired or cancelled booking gives its seats back ==='

-- 64 -------------------------------------------------------------------
DO $$
DECLARE b1 int; b2 int; s int[]; before int; after int; n int;
BEGIN
    SELECT array_agg(seat_id) INTO s
    FROM (SELECT ss.seat_id FROM seat_status ss, t
          WHERE ss.performance_id = t.p1 AND ss.seat_id = ANY (t.e) AND ss.state = 'AVAILABLE'
          ORDER BY ss.seat_id LIMIT 2) x;
    SELECT seats_remaining INTO before FROM performance WHERE performance_id = (SELECT p1 FROM t);

    -- a confirmed booking of two seats is cancelled ...
    INSERT INTO booking (performance_id, customer_id, channel)
        SELECT p1, cust, 'ONLINE' FROM t RETURNING booking_id INTO b1;
    CALL hold_seats(b1, s);
    CALL confirm_booking(b1);
    CALL cancel_booking(b1);

    -- ... so another booking can hold the same seats, and its hold expires
    INSERT INTO booking (performance_id, customer_id, channel)
        SELECT p1, cust, 'ONLINE' FROM t RETURNING booking_id INTO b2;
    CALL hold_seats(b2, s);
    UPDATE booking SET status = 'EXPIRED' WHERE booking_id = b2;

    SELECT count(*) INTO n FROM seat_status
    WHERE performance_id = (SELECT p1 FROM t) AND seat_id = ANY (s) AND state = 'AVAILABLE';
    SELECT seats_remaining INTO after FROM performance WHERE performance_id = (SELECT p1 FROM t);
    IF n <> 2 OR after <> before THEN
        RAISE EXCEPTION 'FAIL: % of the 2 seats are free again, seats_remaining is % instead of %',
            n, after, before;
    END IF;
    RAISE NOTICE 'PASS  BR3 seats come back    cancelled, then expired: both seats free, seats_remaining back at %', after;
END $$;

\echo ''
\echo 'All tests finished. Rolling back; the database is left unchanged.'
ROLLBACK;
