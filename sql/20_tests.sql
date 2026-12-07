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
        SELECT p.performance_id, c.category_id, 0.00
        FROM performance p, ticket_category c WHERE c.code = 'TVIP';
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
    UPDATE performance SET seats_remaining = -1;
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

\echo ''
\echo '=== positive tests: each statement below MUST be accepted ==='

-- 14 -------------------------------------------------------------------
DO $$
DECLARE n int;
BEGIN
    INSERT INTO price_list (performance_id, category_id, price)
        SELECT p.performance_id, c.category_id, 750.00
        FROM performance p, ticket_category c WHERE c.code = 'TVIP';
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL: a valid price was rejected'; END IF;
    RAISE NOTICE 'PASS  a valid price list row is accepted';
END $$;

-- 15 -------------------------------------------------------------------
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

-- 16 -------------------------------------------------------------------
DO $$ BEGIN
    INSERT INTO event (organizer_id, title, event_kind, playwright, director, age_limit)
        SELECT organizer_id, 'Test Oyunu', 'THEATRE', 'Yazar', 'Yönetmen', 12
        FROM organizer WHERE name = 'Test Organizatör';
    RAISE NOTICE 'PASS  a valid theatre event is accepted';
END $$;

\echo ''
\echo 'All tests finished. Rolling back; the database is left unchanged.'
ROLLBACK;
