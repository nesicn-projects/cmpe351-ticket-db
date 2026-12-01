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


-- ===========================================================================
-- Part 2 of 3: organizers, events, performances and price lists.
-- ===========================================================================

-- -------------------------------------------------------------- organizer
-- commission_rate and contract_fee are the confidential columns of BR12.
-- Nothing here hides them yet: that is done with column privileges and the
-- view v_organizer_directory in 04_views.sql and the security part.
CREATE TABLE ticket.organizer (
    organizer_id    int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name            text NOT NULL,
    organizer_kind  ticket.organizer_kind NOT NULL,
    email           text NOT NULL,
    commission_rate ticket.percent   NOT NULL,   -- confidential (BR12)
    contract_fee    ticket.money_try NOT NULL,   -- confidential (BR12)
    contract_year   smallint NOT NULL,

    CONSTRAINT organizer_name_uq   UNIQUE (name),
    CONSTRAINT organizer_email_uq  UNIQUE (email),
    CONSTRAINT organizer_email_ck  CHECK (email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
    CONSTRAINT organizer_year_ck   CHECK (contract_year BETWEEN 2020 AND 2100)
);


-- ------------------------------------------------------------------ event
-- Specialization, modelled as one table with a disjoint discriminator and
-- nullable subtype columns (justified in docs/02_er_diagram.md section 3.4).
-- event_subtype_ck is what pays for that choice: it makes the three subtypes
-- disjoint and complete, so a row can never carry two kinds of event at once
-- and can never be missing the columns its own kind requires.
CREATE TABLE ticket.event (
    event_id     int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    organizer_id int  NOT NULL REFERENCES ticket.organizer
                               ON DELETE RESTRICT ON UPDATE CASCADE,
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
        CASE event_kind
            WHEN 'CONCERT' THEN artist_name IS NOT NULL
                 AND num_nonnulls(playwright, director, age_limit,
                                  film_title, language, is_subtitled) = 0
            WHEN 'THEATRE' THEN playwright IS NOT NULL AND director IS NOT NULL
                 AND num_nonnulls(artist_name, genre,
                                  film_title, language, is_subtitled) = 0
            WHEN 'FILM'    THEN film_title IS NOT NULL AND language IS NOT NULL
                                AND is_subtitled IS NOT NULL
                 AND num_nonnulls(artist_name, genre,
                                  playwright, director, age_limit) = 0
        END
    )
);


-- ------------------------------------------------------------ performance
-- seats_remaining is stored although it is derivable. It is named by BR1 and
-- BR6 and read by the almost-sold-out view for every performance. One trigger
-- owns it (03_triggers.sql) and no role is granted UPDATE on it.
CREATE TABLE ticket.performance (
    performance_id  int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    event_id        int NOT NULL REFERENCES ticket.event
                                 ON DELETE RESTRICT ON UPDATE CASCADE,
    hall_id         int NOT NULL REFERENCES ticket.hall
                                 ON DELETE RESTRICT ON UPDATE CASCADE,
    starts_at       timestamptz NOT NULL,
    ends_at         timestamptz NOT NULL,
    seats_remaining int NOT NULL DEFAULT 0,
    perf_status     ticket.perf_status NOT NULL DEFAULT 'SCHEDULED',

    -- a hall cannot open two performances at the same moment. The stronger
    -- rule, that two performances in one hall never overlap at all, needs an
    -- exclusion constraint and is one of the scenario's bonus features.
    CONSTRAINT performance_hall_start_uq UNIQUE (hall_id, starts_at),
    CONSTRAINT performance_time_ck       CHECK (ends_at > starts_at),
    CONSTRAINT performance_seats_ck      CHECK (seats_remaining >= 0)   -- BR1
);


-- ------------------------------------------------------------- price list
-- The M:N relationship between a performance and a ticket category, carrying
-- the price. This is the table that makes category_code -> list_price false in
-- my schema, which is the extra question of Part B2.
CREATE TABLE ticket.price_list (
    performance_id int NOT NULL REFERENCES ticket.performance
                                ON DELETE CASCADE  ON UPDATE CASCADE,
    category_id    int NOT NULL REFERENCES ticket.ticket_category
                                ON DELETE RESTRICT ON UPDATE CASCADE,
    price          ticket.money_try NOT NULL,

    PRIMARY KEY (performance_id, category_id),
    -- the data must look real: a ticket is never free
    CONSTRAINT price_positive_ck CHECK (price > 0)
);
