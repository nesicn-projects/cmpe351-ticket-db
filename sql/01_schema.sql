-- 01_schema.sql — Scenario S4, Event Ticketing (Ladin Tickets)
-- Part 1 of 3: the schema itself, the shared types, and the seat map:
--              venue, hall, ticket_category, section, seat.
--
-- Conventions used in every table of this project
--   * every primary key is an identity column, so keys are never reused and never edited;
--   * every foreign key states ON DELETE explicitly, because BR10 turns on those choices;
--   * ON UPDATE CASCADE is written out everywhere as well. Identity keys never change,
--     so it can never fire — it is recorded so the intent is in the schema, not in my head;
--   * money is the domain money_try, which refuses a negative amount anywhere it is used.

CREATE SCHEMA ticket;
SET search_path = ticket, public;


-- ----------------------------------------------------------------- domains
-- One domain for every amount in the database. Writing the rule once means a
-- negative price, fee, payment or refund is impossible in any table (BR8, BR9).
CREATE DOMAIN ticket.money_try AS numeric(12, 2)
    CHECK (VALUE >= 0);

CREATE DOMAIN ticket.percent AS numeric(5, 2)
    CHECK (VALUE >= 0 AND VALUE <= 100);


-- ------------------------------------------------------------------- enums
-- Enumerated types rather than text + CHECK: the allowed values live in one
-- place, and a typo in a procedure fails at parse time instead of at run time.
CREATE TYPE ticket.seat_state     AS ENUM ('AVAILABLE', 'HELD', 'SOLD', 'BLOCKED');
CREATE TYPE ticket.booking_status AS ENUM ('HELD', 'CONFIRMED', 'CHECKED_IN', 'CANCELLED', 'EXPIRED');
CREATE TYPE ticket.sales_channel  AS ENUM ('ONLINE', 'BOX_OFFICE');
CREATE TYPE ticket.event_kind     AS ENUM ('CONCERT', 'THEATRE', 'FILM');
CREATE TYPE ticket.payment_method AS ENUM ('CARD', 'CASH', 'VOUCHER');
CREATE TYPE ticket.organizer_kind AS ENUM ('PRODUCTION_COMPANY', 'CONCERT_PROMOTER', 'FILM_DISTRIBUTOR');
CREATE TYPE ticket.perf_status    AS ENUM ('SCHEDULED', 'CANCELLED', 'FINISHED');


-- ------------------------------------------------------------------ venue
CREATE TABLE ticket.venue (
    venue_id  int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name      text NOT NULL,
    city      text NOT NULL,
    address   text NOT NULL,

    CONSTRAINT venue_name_uq  UNIQUE (name),
    -- Ladin Tickets works in these six cities only; a venue anywhere else is a data error.
    CONSTRAINT venue_city_ck  CHECK (city IN ('Istanbul', 'Ankara', 'Izmir',
                                              'Bursa', 'Antalya', 'Eskisehir'))
);


-- ------------------------------------------------------------------- hall
CREATE TABLE ticket.hall (
    hall_id   int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    venue_id  int  NOT NULL REFERENCES ticket.venue
                            ON DELETE RESTRICT ON UPDATE CASCADE,
    name      text NOT NULL,
    floor_no  smallint NOT NULL DEFAULT 0,

    -- a hall's name is unique inside its venue, not across the company
    CONSTRAINT hall_venue_name_uq UNIQUE (venue_id, name),
    CONSTRAINT hall_floor_ck      CHECK (floor_no BETWEEN -2 AND 10)
);


-- -------------------------------------------------------- ticket category
CREATE TABLE ticket.ticket_category (
    category_id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code        text NOT NULL,
    name        text NOT NULL,
    -- lower rank = better seat; used to order a seat map and to sanity-check prices
    rank        smallint NOT NULL,

    CONSTRAINT category_code_uq   UNIQUE (code),
    CONSTRAINT category_rank_uq   UNIQUE (rank),
    CONSTRAINT category_code_ck   CHECK (code = upper(code) AND code <> ''),
    CONSTRAINT category_rank_ck   CHECK (rank BETWEEN 1 AND 20)
);


-- ---------------------------------------------------------------- section
CREATE TABLE ticket.section (
    section_id  int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    hall_id     int  NOT NULL REFERENCES ticket.hall
                              ON DELETE RESTRICT ON UPDATE CASCADE,
    code        text NOT NULL,
    -- "every section belongs to a ticket category"
    category_id int  NOT NULL REFERENCES ticket.ticket_category
                              ON DELETE RESTRICT ON UPDATE CASCADE,

    CONSTRAINT section_hall_code_uq UNIQUE (hall_id, code),
    CONSTRAINT section_code_ck      CHECK (code = upper(code) AND code <> '')
);


-- ------------------------------------------------------------------- seat
-- Weak entity: a seat is identified inside its section by row and number.
-- seat_id is a surrogate so that the five tables referring to a seat carry one
-- column instead of three; seat_natural_uq is the real identity and is what
-- actually enforces the weak-entity rule.
CREATE TABLE ticket.seat (
    seat_id     int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    section_id  int  NOT NULL REFERENCES ticket.section
                              ON DELETE RESTRICT ON UPDATE CASCADE,
    row_label   text     NOT NULL,
    seat_number smallint NOT NULL,

    CONSTRAINT seat_natural_uq  UNIQUE (section_id, row_label, seat_number),
    CONSTRAINT seat_row_ck      CHECK (row_label ~ '^[A-Z]{1,2}$'),
    CONSTRAINT seat_number_ck   CHECK (seat_number BETWEEN 1 AND 200)
);

-- The label a customer sees ("PAR-C12") is derived, never stored: storing it
-- would duplicate three columns that already determine it.
CREATE FUNCTION ticket.seat_label(p_seat_id int) RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT sc.code || '-' || s.row_label || s.seat_number
    FROM   ticket.seat s
           JOIN ticket.section sc ON sc.section_id = s.section_id
    WHERE  s.seat_id = p_seat_id;
$$;
