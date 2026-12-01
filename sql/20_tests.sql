-- 20_tests.sql — negative and positive tests for the constraints in the schema.
--
--   psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql
--     every test prints PASS            -> exit code 0
--     any test that should have failed  -> an exception, exit code 3
--
-- Each negative test performs a statement that MUST be rejected. If the database
-- rejects it, the EXCEPTION handler prints PASS. If the statement unexpectedly
-- succeeds, the test raises an exception itself and the script stops with a
-- non-zero exit code, so a missing constraint can never pass unnoticed.
--
-- Everything runs inside one transaction that is rolled back at the end, so the
-- script leaves no rows behind and can be run any number of times.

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
DO $$ BEGIN
    INSERT INTO ticket.venue (name, city, address) VALUES ('Yurtdışı', 'Paris', 'x');
    RAISE EXCEPTION 'FAIL: venue_city_ck accepted a city outside the six';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'PASS  venue_city_ck          rejects a city outside the six';
END $$;

-- 2 --------------------------------------------------------------------
DO $$ BEGIN
    INSERT INTO ticket.seat (section_id, row_label, seat_number)
        SELECT section_id, 'A', 1 FROM ticket.section WHERE code = 'TPAR';
    RAISE EXCEPTION 'FAIL: seat_natural_uq accepted a duplicate seat';
EXCEPTION WHEN unique_violation THEN
    RAISE NOTICE 'PASS  seat_natural_uq        rejects the same row+number twice in a section';
END $$;

-- 3 --------------------------------------------------------------------
DO $$ BEGIN
    INSERT INTO ticket.seat (section_id, row_label, seat_number)
        SELECT section_id, 'a12', 5 FROM ticket.section WHERE code = 'TPAR';
    RAISE EXCEPTION 'FAIL: seat_row_ck accepted a malformed row label';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'PASS  seat_row_ck            rejects a malformed row label';
END $$;

-- 4 --------------------------------------------------------------------
DO $$ BEGIN
    DELETE FROM ticket.venue WHERE name = 'Test Sahne';
    RAISE EXCEPTION 'FAIL: BR10 allowed deleting a venue that still has a hall';
EXCEPTION WHEN foreign_key_violation THEN
    RAISE NOTICE 'PASS  BR10 ON DELETE RESTRICT keeps a referenced venue';
END $$;

-- 5 --------------------------------------------------------------------
DO $$ BEGIN
    INSERT INTO ticket.event (organizer_id, title, event_kind, artist_name, playwright, director)
        SELECT organizer_id, 'Karışık Tür', 'CONCERT', 'A', 'B', 'C'
        FROM ticket.organizer WHERE name = 'Test Organizatör';
    RAISE EXCEPTION 'FAIL: event_subtype_ck accepted a concert carrying theatre columns';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'PASS  event_subtype_ck       specialization is disjoint';
END $$;

-- 6 --------------------------------------------------------------------
DO $$ BEGIN
    INSERT INTO ticket.event (organizer_id, title, event_kind, language, is_subtitled)
        SELECT organizer_id, 'Eksik Film', 'FILM', 'Türkçe', false
        FROM ticket.organizer WHERE name = 'Test Organizatör';
    RAISE EXCEPTION 'FAIL: event_subtype_ck accepted a film without a film title';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'PASS  event_subtype_ck       specialization is complete';
END $$;

-- 7 --------------------------------------------------------------------
DO $$ BEGIN
    INSERT INTO ticket.performance (event_id, hall_id, starts_at, ends_at)
        SELECT e.event_id, h.hall_id, '2026-06-02 20:00+03', '2026-06-02 19:00+03'
        FROM ticket.event e, ticket.hall h
        WHERE e.title = 'Test Konseri' AND h.name = 'Test Salon';
    RAISE EXCEPTION 'FAIL: performance_time_ck accepted an end before the start';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'PASS  performance_time_ck    rejects an end before the start';
END $$;

-- 8 --------------------------------------------------------------------
DO $$ BEGIN
    INSERT INTO ticket.performance (event_id, hall_id, starts_at, ends_at)
        SELECT e.event_id, h.hall_id, '2026-06-01 20:00+03', '2026-06-01 23:00+03'
        FROM ticket.event e, ticket.hall h
        WHERE e.title = 'Test Konseri' AND h.name = 'Test Salon';
    RAISE EXCEPTION 'FAIL: two performances started in one hall at the same moment';
EXCEPTION WHEN unique_violation THEN
    RAISE NOTICE 'PASS  performance_hall_start_uq  one hall cannot start two at once';
END $$;

-- 9 --------------------------------------------------------------------
DO $$ BEGIN
    INSERT INTO ticket.price_list (performance_id, category_id, price)
        SELECT p.performance_id, c.category_id, 0.00
        FROM ticket.performance p, ticket.ticket_category c WHERE c.code = 'TVIP';
    RAISE EXCEPTION 'FAIL: price_positive_ck accepted a ticket priced at 0';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'PASS  price_positive_ck      rejects a ticket priced at 0';
END $$;

-- 10 -------------------------------------------------------------------
DO $$ BEGIN
    UPDATE ticket.performance SET seats_remaining = -1;
    RAISE EXCEPTION 'FAIL: BR1 allowed seats_remaining to go negative';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'PASS  BR1 performance_seats_ck  seats_remaining never goes negative';
END $$;

-- 11 -------------------------------------------------------------------
DO $$ BEGIN
    PERFORM (-1)::ticket.money_try;
    RAISE EXCEPTION 'FAIL: domain money_try accepted a negative amount';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'PASS  domain money_try       rejects a negative amount';
END $$;

-- 12 -------------------------------------------------------------------
DO $$ BEGIN
    PERFORM (150)::ticket.percent;
    RAISE EXCEPTION 'FAIL: domain percent accepted a value above 100';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'PASS  domain percent         rejects a value above 100';
END $$;

-- 13 -------------------------------------------------------------------
DO $$ BEGIN
    INSERT INTO ticket.organizer (name, organizer_kind, email,
                                  commission_rate, contract_fee, contract_year)
        VALUES ('Hatalı Eposta', 'FILM_DISTRIBUTOR', 'not-an-email', 10, 500, 2026);
    RAISE EXCEPTION 'FAIL: organizer_email_ck accepted a malformed address';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'PASS  organizer_email_ck     rejects a malformed address';
END $$;

\echo ''
\echo '=== positive tests: each statement below MUST be accepted ==='

-- 14 -------------------------------------------------------------------
DO $$
DECLARE n int;
BEGIN
    INSERT INTO ticket.price_list (performance_id, category_id, price)
        SELECT p.performance_id, c.category_id, 750.00
        FROM ticket.performance p, ticket.ticket_category c WHERE c.code = 'TVIP';
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL: a valid price list row was not inserted'; END IF;
    RAISE NOTICE 'PASS  a valid price list row is accepted';
END $$;

-- 15 -------------------------------------------------------------------
DO $$
DECLARE label text;
BEGIN
    SELECT ticket.seat_label(seat_id) INTO label
    FROM ticket.seat s JOIN ticket.section sc USING (section_id) WHERE sc.code = 'TPAR';
    IF label <> 'TPAR-A1' THEN
        RAISE EXCEPTION 'FAIL: seat_label returned % instead of TPAR-A1', label;
    END IF;
    RAISE NOTICE 'PASS  seat_label derives % from section, row and number', label;
END $$;

-- 16 -------------------------------------------------------------------
DO $$ BEGIN
    INSERT INTO ticket.event (organizer_id, title, event_kind, playwright, director, age_limit)
        SELECT organizer_id, 'Test Oyunu', 'THEATRE', 'Yazar', 'Yönetmen', 12
        FROM ticket.organizer WHERE name = 'Test Organizatör';
    RAISE NOTICE 'PASS  a valid theatre event is accepted';
END $$;

\echo ''
\echo 'All tests finished. Rolling back; the database is left unchanged.'
ROLLBACK;
