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


-- ===========================================================================
-- Part 3 of 3: people, bookings, money, seat state and the audit log.
-- Same rules as parts 1 and 2: identity PKs, every FK writes ON DELETE and
-- ON UPDATE, money only through the money_try domain.
-- ===========================================================================

-- --------------------------------------------------------------- customer
-- Customers live in more cities than the six Ladin sells in, so city has no
-- CHECK here (venue.city does).
CREATE TABLE ticket.customer (
    customer_id int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name   text NOT NULL,
    email       text NOT NULL UNIQUE,
    phone       text,
    city        text NOT NULL,
    created_at  timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT customer_email_ck CHECK (email LIKE '%_@_%.__%')
);


-- ------------------------------------------------------------------ staff
-- Two modelling cases live in this table:
--   * supervisor_id is the recursive relationship (staff supervises staff);
--   * section_id is the usher's own section. staff_section_uq exists only so
--     that usher_assignment can point at (staff_id, section_id) with one FK.
--     That is what keeps B3's dependency usher -> section true without a
--     trigger (docs/03_normalization.md).
-- venue_id NULL means the head office.
-- login_name ties a staff member to a database login. check_in_ticket() has no
-- staff parameter, so it finds the door staff by the user who calls it; staff
-- with no database login simply leave it empty.
CREATE TABLE ticket.staff (
    staff_id      int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name     text NOT NULL,
    job_title     text NOT NULL,
    venue_id      int  REFERENCES ticket.venue   ON DELETE RESTRICT ON UPDATE CASCADE,
    supervisor_id int  REFERENCES ticket.staff   ON DELETE RESTRICT ON UPDATE CASCADE,
    section_id    int  REFERENCES ticket.section ON DELETE RESTRICT ON UPDATE CASCADE,
    hired_on      date NOT NULL,
    login_name    text UNIQUE,

    CONSTRAINT staff_section_uq UNIQUE (staff_id, section_id),
    CONSTRAINT staff_boss_ck    CHECK (supervisor_id <> staff_id)  -- nobody is their own boss
);


-- ------------------------------------------------------------- promo code
CREATE TABLE ticket.promo_code (
    promo_code_id   int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code            text NOT NULL UNIQUE,
    discount_pct    ticket.percent NOT NULL,
    valid_from      date NOT NULL,
    valid_to        date NOT NULL,
    max_redemptions int  NOT NULL,

    CONSTRAINT promo_code_ck     CHECK (code = upper(code)),
    CONSTRAINT promo_period_ck   CHECK (valid_to >= valid_from),   -- BR5
    CONSTRAINT promo_max_ck      CHECK (max_redemptions > 0),
    CONSTRAINT promo_discount_ck CHECK (discount_pct > 0)
);


-- ---------------------------------------------------------------- booking
-- total_amount is stored although BR9 derives it from the lines, the discount,
-- the 10.00 TRY fee per ticket and 20 % VAT; a trigger will keep it correct
-- (03_triggers.sql) and query 8 checks it against the lines.
CREATE TABLE ticket.booking (
    booking_id     int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    performance_id int NOT NULL REFERENCES ticket.performance ON DELETE RESTRICT ON UPDATE CASCADE,
    customer_id    int NOT NULL REFERENCES ticket.customer    ON DELETE RESTRICT ON UPDATE CASCADE,
    clerk_staff_id int          REFERENCES ticket.staff       ON DELETE RESTRICT ON UPDATE CASCADE,
    channel        ticket.sales_channel  NOT NULL,
    status         ticket.booking_status NOT NULL DEFAULT 'HELD',
    held_at        timestamptz NOT NULL DEFAULT now(),
    confirmed_at   timestamptz,
    total_amount   ticket.money_try NOT NULL DEFAULT 0,

    -- a box-office sale has a clerk, an online sale has none
    CONSTRAINT booking_clerk_ck   CHECK ((channel = 'BOX_OFFICE') = (clerk_staff_id IS NOT NULL)),
    CONSTRAINT booking_confirm_ck CHECK (confirmed_at IS NULL OR confirmed_at >= held_at)
);


-- ----------------------------------------------------------- booking line
-- Weak entity: a line is identified by its booking plus its line number, and
-- one line is one ticket for one seat. unit_price is copied in at booking
-- time, so a later price change never moves an old booking (BR4).
CREATE TABLE ticket.booking_line (
    booking_id int NOT NULL REFERENCES ticket.booking ON DELETE CASCADE  ON UPDATE CASCADE,
    line_no    smallint NOT NULL,
    seat_id    int NOT NULL REFERENCES ticket.seat    ON DELETE RESTRICT ON UPDATE CASCADE,
    unit_price ticket.money_try NOT NULL,

    PRIMARY KEY (booking_id, line_no),
    CONSTRAINT line_seat_uq  UNIQUE (booking_id, seat_id),  -- one seat once per booking
    CONSTRAINT line_no_ck    CHECK (line_no > 0),
    CONSTRAINT line_price_ck CHECK (unit_price > 0)
);


-- ------------------------------------------------------- promo redemption
-- BR5 counts redemptions as rows of this table, never as a counter column on
-- promo_code. That is deliberate: the write-skew experiment of Part G needs
-- two sessions to count rows that neither of them can see.
-- The primary key is the booking, which is BR5's "a booking uses at most one
-- promo code": a second code for the same booking has nowhere to go.
CREATE TABLE ticket.promo_redemption (
    promo_code_id int NOT NULL REFERENCES ticket.promo_code ON DELETE RESTRICT ON UPDATE CASCADE,
    booking_id    int NOT NULL REFERENCES ticket.booking    ON DELETE CASCADE  ON UPDATE CASCADE,
    redeemed_at   timestamptz NOT NULL DEFAULT now(),

    PRIMARY KEY (booking_id)   -- BR5: one promo code per booking
);


-- ---------------------------------------------------------------- payment
CREATE TABLE ticket.payment (
    payment_id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    booking_id int NOT NULL REFERENCES ticket.booking ON DELETE RESTRICT ON UPDATE CASCADE,
    method     ticket.payment_method NOT NULL,
    amount     ticket.money_try NOT NULL,
    paid_at    timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT payment_amount_ck CHECK (amount > 0)
);


-- ----------------------------------------------------------------- refund
-- BR8 (refunds never exceed what was paid) compares sums over two tables, so
-- it cannot be a CHECK; the refund trigger in 03_triggers.sql enforces it.
CREATE TABLE ticket.refund (
    refund_id   int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    payment_id  int NOT NULL REFERENCES ticket.payment ON DELETE RESTRICT ON UPDATE CASCADE,
    amount      ticket.money_try NOT NULL,
    refunded_at timestamptz NOT NULL DEFAULT now(),
    reason      text,

    CONSTRAINT refund_amount_ck CHECK (amount > 0)
);


-- --------------------------------------------------------------- check-in
-- BR3's "a ticket is checked in at most once" is a key constraint here: the
-- primary key is the ticket itself, so a second check-in cannot be inserted.
CREATE TABLE ticket.check_in (
    booking_id    int NOT NULL,
    line_no       smallint NOT NULL,
    door_staff_id int NOT NULL REFERENCES ticket.staff ON DELETE RESTRICT ON UPDATE CASCADE,
    gate          text NOT NULL,
    checked_at    timestamptz NOT NULL DEFAULT now(),

    PRIMARY KEY (booking_id, line_no),
    CONSTRAINT check_in_line_fk FOREIGN KEY (booking_id, line_no)
        REFERENCES ticket.booking_line ON DELETE CASCADE ON UPDATE CASCADE
);


-- ------------------------------------------------------- usher assignment
-- Part B3's 3NF-but-not-BCNF table, kept that way on purpose.
--   (performance, section) -> usher   is the primary key;
--   usher -> section                  is the dependency that breaks BCNF.
-- The composite FK into staff_section_uq enforces the second one, so the
-- table may stay un-decomposed without a trigger.
CREATE TABLE ticket.usher_assignment (
    performance_id int NOT NULL REFERENCES ticket.performance ON DELETE RESTRICT ON UPDATE CASCADE,
    section_id     int NOT NULL,
    usher_staff_id int NOT NULL,

    PRIMARY KEY (performance_id, section_id),
    CONSTRAINT usher_staff_section_fk FOREIGN KEY (usher_staff_id, section_id)
        REFERENCES ticket.staff (staff_id, section_id) ON DELETE RESTRICT ON UPDATE CASCADE
);


-- ------------------------------------------------------------ seat status
-- The current state of one seat for one performance. The primary key is BR1:
-- a seat cannot be held or sold twice for the same performance.
-- Only the procedures may write here; no role gets UPDATE on it.
CREATE TABLE ticket.seat_status (
    performance_id int NOT NULL REFERENCES ticket.performance ON DELETE CASCADE  ON UPDATE CASCADE,
    seat_id        int NOT NULL REFERENCES ticket.seat        ON DELETE RESTRICT ON UPDATE CASCADE,
    state          ticket.seat_state NOT NULL DEFAULT 'AVAILABLE',
    booking_id     int          REFERENCES ticket.booking     ON DELETE RESTRICT ON UPDATE CASCADE,
    changed_at     timestamptz NOT NULL DEFAULT now(),

    PRIMARY KEY (performance_id, seat_id),
    -- a held or sold seat belongs to a booking, a free or blocked one does not
    CONSTRAINT seat_status_booking_ck
        CHECK ((state IN ('HELD', 'SOLD')) = (booking_id IS NOT NULL))
);


-- ---------------------------------------------------- seat status history
-- BR6: every change is a row here, and the trigger on this table is what
-- maintains seat_status and performance.seats_remaining. This is also the
-- large table of Part F (>= 300,000 extra rows), hence the bigint key.
CREATE TABLE ticket.seat_status_history (
    history_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    performance_id int NOT NULL REFERENCES ticket.performance ON DELETE CASCADE  ON UPDATE CASCADE,
    seat_id        int NOT NULL REFERENCES ticket.seat        ON DELETE RESTRICT ON UPDATE CASCADE,
    old_state      ticket.seat_state,
    new_state      ticket.seat_state NOT NULL,
    booking_id     int          REFERENCES ticket.booking     ON DELETE RESTRICT ON UPDATE CASCADE,
    changed_at     timestamptz NOT NULL DEFAULT now(),
    changed_by     text NOT NULL DEFAULT current_user,

    CONSTRAINT history_change_ck CHECK (old_state IS DISTINCT FROM new_state)
);


-- -------------------------------------------------------------- audit log
-- BR11: price-list and contract-term changes, written by the audit trigger as
-- jsonb with current_user and now().
CREATE TABLE ticket.audit_log (
    audit_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_name text NOT NULL,
    row_key    text NOT NULL,
    old_value  jsonb,
    new_value  jsonb,
    changed_by text NOT NULL DEFAULT current_user,
    changed_at timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT audit_value_ck CHECK (old_value IS NOT NULL OR new_value IS NOT NULL)
);
