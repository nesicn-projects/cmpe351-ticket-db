-- 01_schema.sql — Scenario S4, Event Ticketing (Ladin Tickets)
-- Part 1 of 3: shared types and the seat map (venue, hall, ticket_category, section, seat).
--
-- Rules I followed in every table:
--   * every PK is an identity column (never reused, never edited);
--   * every FK writes ON DELETE and ON UPDATE explicitly, because BR10 depends on it;
--   * money columns use the money_try domain, so a negative amount is never possible.

CREATE SCHEMA ticket;
SET search_path = ticket, public;


-- ---------------------------------------------------------------- domains
CREATE DOMAIN ticket.money_try AS numeric(12, 2) CHECK (VALUE >= 0);
CREATE DOMAIN ticket.percent   AS numeric(5, 2)  CHECK (VALUE BETWEEN 0 AND 100);


-- ------------------------------------------------------------------ enums
CREATE TYPE ticket.seat_state     AS ENUM ('AVAILABLE', 'HELD', 'SOLD', 'BLOCKED');
CREATE TYPE ticket.booking_status AS ENUM ('HELD', 'CONFIRMED', 'CHECKED_IN', 'CANCELLED', 'EXPIRED');
CREATE TYPE ticket.sales_channel  AS ENUM ('ONLINE', 'BOX_OFFICE');
CREATE TYPE ticket.event_kind     AS ENUM ('CONCERT', 'THEATRE', 'FILM');
CREATE TYPE ticket.payment_method AS ENUM ('CARD', 'CASH', 'VOUCHER');
CREATE TYPE ticket.organizer_kind AS ENUM ('PRODUCTION_COMPANY', 'CONCERT_PROMOTER', 'FILM_DISTRIBUTOR');
CREATE TYPE ticket.perf_status    AS ENUM ('SCHEDULED', 'CANCELLED', 'FINISHED');


-- ------------------------------------------------------------------ venue
CREATE TABLE ticket.venue (
    venue_id int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name     text NOT NULL UNIQUE,
    city     text NOT NULL,
    address  text NOT NULL,

    -- Ladin Tickets only operates in these six cities
    CONSTRAINT venue_city_ck CHECK (city IN ('Istanbul', 'Ankara', 'Izmir',
                                              'Bursa', 'Antalya', 'Eskisehir'))
);


-- ------------------------------------------------------------------- hall
CREATE TABLE ticket.hall (
    hall_id  int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    venue_id int  NOT NULL REFERENCES ticket.venue ON DELETE RESTRICT ON UPDATE CASCADE,
    name     text NOT NULL,
    floor_no smallint NOT NULL DEFAULT 0,

    CONSTRAINT hall_venue_name_uq UNIQUE (venue_id, name),  -- name unique per venue
    CONSTRAINT hall_floor_ck      CHECK (floor_no BETWEEN -2 AND 10)
);


-- -------------------------------------------------------- ticket category
CREATE TABLE ticket.ticket_category (
    category_id int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code        text NOT NULL UNIQUE,
    name        text NOT NULL,
    rank        smallint NOT NULL UNIQUE,   -- lower rank = better seat

    CONSTRAINT category_code_ck CHECK (code = upper(code)),
    CONSTRAINT category_rank_ck CHECK (rank BETWEEN 1 AND 20)
);


-- ---------------------------------------------------------------- section
CREATE TABLE ticket.section (
    section_id  int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    hall_id     int  NOT NULL REFERENCES ticket.hall           ON DELETE RESTRICT ON UPDATE CASCADE,
    code        text NOT NULL,
    category_id int  NOT NULL REFERENCES ticket.ticket_category ON DELETE RESTRICT ON UPDATE CASCADE,

    CONSTRAINT section_hall_code_uq UNIQUE (hall_id, code),
    CONSTRAINT section_code_ck      CHECK (code = upper(code))
);


-- ------------------------------------------------------------------- seat
-- Weak entity: a seat is identified by (section, row, number), not on its own.
-- seat_id is only a surrogate key so other tables can reference one column
-- instead of three; seat_natural_uq is what really enforces the weak entity.
CREATE TABLE ticket.seat (
    seat_id     int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    section_id  int  NOT NULL REFERENCES ticket.section ON DELETE RESTRICT ON UPDATE CASCADE,
    row_label   text     NOT NULL,
    seat_number smallint NOT NULL,

    CONSTRAINT seat_natural_uq UNIQUE (section_id, row_label, seat_number),
    CONSTRAINT seat_row_ck     CHECK (row_label ~ '^[A-Z]+$'),
    CONSTRAINT seat_number_ck  CHECK (seat_number BETWEEN 1 AND 200)
);

-- The label a customer sees ("PAR-A1") is derived, never stored.
CREATE FUNCTION ticket.seat_label(p_seat_id int) RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT sc.code || '-' || s.row_label || s.seat_number
    FROM   ticket.seat s JOIN ticket.section sc ON sc.section_id = s.section_id
    WHERE  s.seat_id = p_seat_id;
$$;


-- ===========================================================================
-- Part 2 of 3: organizers, events, performances and price lists.
-- ===========================================================================

-- -------------------------------------------------------------- organizer
-- commission_rate and contract_fee are the confidential columns of BR12.
-- They get hidden later with column privileges and a view, not here.
CREATE TABLE ticket.organizer (
    organizer_id    int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name            text NOT NULL UNIQUE,
    organizer_kind  ticket.organizer_kind NOT NULL,
    email           text NOT NULL UNIQUE,
    commission_rate ticket.percent   NOT NULL,
    contract_fee    ticket.money_try NOT NULL,
    contract_year   smallint NOT NULL,

    CONSTRAINT organizer_email_ck CHECK (email LIKE '%_@_%.__%'),
    CONSTRAINT organizer_year_ck  CHECK (contract_year BETWEEN 2020 AND 2100)
);


-- ------------------------------------------------------------------ event
-- Specialization as one table: event_kind picks CONCERT / THEATRE / FILM,
-- and only that subtype's columns may be filled in (event_subtype_ck).
CREATE TABLE ticket.event (
    event_id     int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    organizer_id int  NOT NULL REFERENCES ticket.organizer ON DELETE RESTRICT ON UPDATE CASCADE,
    title        text NOT NULL,
    event_kind   ticket.event_kind NOT NULL,

    artist_name  text,      -- CONCERT
    genre        text,      -- CONCERT
    playwright   text,      -- THEATRE
    director     text,      -- THEATRE
    age_limit    smallint,  -- THEATRE
    film_title   text,      -- FILM
    language     text,      -- FILM
    is_subtitled boolean,   -- FILM

    CONSTRAINT event_org_title_uq UNIQUE (organizer_id, title),
    CONSTRAINT event_age_ck       CHECK (age_limit IS NULL OR age_limit BETWEEN 0 AND 21),
    CONSTRAINT event_subtype_ck CHECK (
        (event_kind = 'CONCERT' AND artist_name IS NOT NULL
                     AND playwright IS NULL AND director IS NULL AND film_title IS NULL)
     OR (event_kind = 'THEATRE' AND playwright IS NOT NULL AND director IS NOT NULL
                     AND artist_name IS NULL AND film_title IS NULL)
     OR (event_kind = 'FILM'    AND film_title IS NOT NULL AND language IS NOT NULL
                     AND artist_name IS NULL AND playwright IS NULL)
    )
);


-- ------------------------------------------------------------ performance
-- seats_remaining is stored although it could be derived (BR1, BR6); a
-- trigger will keep it correct (03_triggers.sql, not written yet).
CREATE TABLE ticket.performance (
    performance_id  int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    event_id        int NOT NULL REFERENCES ticket.event ON DELETE RESTRICT ON UPDATE CASCADE,
    hall_id         int NOT NULL REFERENCES ticket.hall  ON DELETE RESTRICT ON UPDATE CASCADE,
    starts_at       timestamptz NOT NULL,
    ends_at         timestamptz NOT NULL,
    seats_remaining int NOT NULL DEFAULT 0,
    perf_status     ticket.perf_status NOT NULL DEFAULT 'SCHEDULED',

    CONSTRAINT performance_hall_start_uq UNIQUE (hall_id, starts_at),  -- one hall, one start time
    CONSTRAINT performance_time_ck       CHECK (ends_at > starts_at),
    CONSTRAINT performance_seats_ck      CHECK (seats_remaining >= 0)  -- BR1
);


-- ------------------------------------------------------------- price list
-- M:N between performance and category, carrying the price.
CREATE TABLE ticket.price_list (
    performance_id int NOT NULL REFERENCES ticket.performance   ON DELETE CASCADE  ON UPDATE CASCADE,
    category_id    int NOT NULL REFERENCES ticket.ticket_category ON DELETE RESTRICT ON UPDATE CASCADE,
    price          ticket.money_try NOT NULL,

    PRIMARY KEY (performance_id, category_id),
    CONSTRAINT price_positive_ck CHECK (price > 0)
);
