-- 03_triggers.sql — the four triggers the scenario requires.
--
--   1. seat_status_history insert  -> maintain seat_status and seats_remaining,
--                                     and refuse a move the current state does
--                                     not allow                      (BR1, BR6)
--   2. booking status update       -> refuse an invalid transition, and give
--                                     the seats of an expired or cancelled
--                                     booking back                        (BR3)
--   3. booking_line / redemption   -> fill the price from the price list, and
--                                     keep the booking total correct whenever
--                                     a line or a promo code is added, changed
--                                     or removed                     (BR4, BR9)
--   4. price_list / organizer      -> write the old and new value to the audit
--                                     log as jsonb                        (BR11)
--   5. promo_redemption insert     -> refuse a code outside its validity
--                                     period or already used up          (BR5)
--   6. payment insert              -> payments never exceed the total     (BR9)
--   7. refund insert               -> refunds never exceed what was paid  (BR8)
--
-- Why the seat map is driven from the history table and not the other way
-- round: BR6 says the current status of a seat is always the result of its
-- latest history row. Making the history the only thing anyone writes to, and
-- deriving seat_status from it in this trigger, is what makes that true by
-- construction instead of by discipline. sql/06_seed.sql relies on it too: it
-- inserts history rows in time order and never touches seat_status itself.

SET search_path = ticket, public;


-- =================================================== 1. seat status history
-- The allowed moves of one seat, which is BR1 read as a state machine:
--     AVAILABLE -> HELD | BLOCKED
--     HELD      -> SOLD | AVAILABLE          (confirmed, or released)
--     SOLD      -> AVAILABLE                 (cancelled after confirmation)
--     BLOCKED   -> AVAILABLE
-- A seat that has no row yet may only be created as AVAILABLE.
CREATE FUNCTION ticket.trg_seat_history() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    current_state ticket.seat_state;
BEGIN
    SELECT state INTO current_state
    FROM ticket.seat_status
    WHERE performance_id = NEW.performance_id AND seat_id = NEW.seat_id;

    -- the row the history claims to be moving away from must be the real one
    IF current_state IS DISTINCT FROM NEW.old_state THEN
        RAISE EXCEPTION
            'seat % of performance % is % now, not % as the history row claims',
            ticket.seat_label(NEW.seat_id), NEW.performance_id,
            coalesce(current_state::text, 'unknown'), coalesce(NEW.old_state::text, 'unknown');
    END IF;

    IF current_state IS NULL THEN
        IF NEW.new_state <> 'AVAILABLE' THEN
            RAISE EXCEPTION 'seat % of performance % must start as AVAILABLE, not %',
                ticket.seat_label(NEW.seat_id), NEW.performance_id, NEW.new_state;
        END IF;
        INSERT INTO ticket.seat_status (performance_id, seat_id, state, booking_id, changed_at)
            VALUES (NEW.performance_id, NEW.seat_id, 'AVAILABLE', NULL, NEW.changed_at);
    ELSE
        IF NOT (   (current_state = 'AVAILABLE' AND NEW.new_state IN ('HELD', 'BLOCKED'))
                OR (current_state = 'HELD'      AND NEW.new_state IN ('SOLD', 'AVAILABLE'))
                OR (current_state = 'SOLD'      AND NEW.new_state = 'AVAILABLE')
                OR (current_state = 'BLOCKED'   AND NEW.new_state = 'AVAILABLE')) THEN
            RAISE EXCEPTION 'seat % of performance % cannot go from % to %',
                ticket.seat_label(NEW.seat_id), NEW.performance_id, current_state, NEW.new_state;
        END IF;
        UPDATE ticket.seat_status
        SET state = NEW.new_state, booking_id = NEW.booking_id, changed_at = NEW.changed_at
        WHERE performance_id = NEW.performance_id AND seat_id = NEW.seat_id;
    END IF;

    -- BR6: seats_remaining is the number of AVAILABLE seats, so it only moves
    -- when a seat enters or leaves that state.
    UPDATE ticket.performance
    SET seats_remaining = seats_remaining
          + (CASE WHEN NEW.new_state = 'AVAILABLE' THEN 1 ELSE 0 END)
          - (CASE WHEN NEW.old_state = 'AVAILABLE' THEN 1 ELSE 0 END)
    WHERE performance_id = NEW.performance_id;

    RETURN NEW;
END;
$$;

CREATE TRIGGER seat_history_ai
AFTER INSERT ON ticket.seat_status_history
FOR EACH ROW EXECUTE FUNCTION ticket.trg_seat_history();


-- ======================================================= 2. booking status
-- BR3: HELD -> CONFIRMED -> CHECKED_IN; EXPIRED only from HELD; CANCELLED from
-- HELD or CONFIRMED. Nothing moves out of CHECKED_IN, EXPIRED or CANCELLED.
-- An expired or cancelled booking gives its seats back: one history row per
-- seat, so the seat trigger frees it and counts it back into seats_remaining.
CREATE FUNCTION ticket.trg_booking_status() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.status = OLD.status THEN
        RETURN NEW;
    END IF;

    IF NOT (   (OLD.status = 'HELD'      AND NEW.status IN ('CONFIRMED', 'EXPIRED', 'CANCELLED'))
            OR (OLD.status = 'CONFIRMED' AND NEW.status IN ('CHECKED_IN', 'CANCELLED'))) THEN
        RAISE EXCEPTION 'booking % cannot go from % to %',
            OLD.booking_id, OLD.status, NEW.status;
    END IF;

    IF NEW.status = 'CONFIRMED' AND NEW.confirmed_at IS NULL THEN
        NEW.confirmed_at := now();
    END IF;

    IF NEW.status IN ('EXPIRED', 'CANCELLED') THEN
        INSERT INTO ticket.seat_status_history (performance_id, seat_id, old_state, new_state)
        SELECT performance_id, seat_id, state, 'AVAILABLE'
        FROM ticket.seat_status
        WHERE booking_id = OLD.booking_id;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER booking_status_bu
BEFORE UPDATE OF status ON ticket.booking
FOR EACH ROW EXECUTE FUNCTION ticket.trg_booking_status();


-- ========================================================= 3. booking line
-- BR4: the price is copied in at booking time, so a later price change never
-- moves an old booking. If the caller gives no price, take today's price for
-- the seat's category from the performance's price list.
-- BR9: total = (lines - promo discount + 10.00 TRY per ticket) + 20 % VAT.
CREATE FUNCTION ticket.trg_booking_line_price() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    perf int;
BEGIN
    SELECT performance_id INTO perf FROM ticket.booking WHERE booking_id = NEW.booking_id;

    IF NEW.unit_price IS NULL THEN
        SELECT pl.price INTO NEW.unit_price
        FROM ticket.seat s
        JOIN ticket.section sc ON sc.section_id = s.section_id
        JOIN ticket.price_list pl ON pl.performance_id = perf
                                 AND pl.category_id = sc.category_id
        WHERE s.seat_id = NEW.seat_id;

        IF NEW.unit_price IS NULL THEN
            RAISE EXCEPTION 'performance % has no price for the category of seat %',
                perf, ticket.seat_label(NEW.seat_id);
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER booking_line_price_bi
BEFORE INSERT ON ticket.booking_line
FOR EACH ROW EXECUTE FUNCTION ticket.trg_booking_line_price();

-- BR9 must hold after every change to what a booking is made of: a line added,
-- a line changed, a line removed, a promo code redeemed or taken back. Each of
-- those has its own trigger below, and all five call the same function, which
-- asks booking_total() in 02_functions.sql for the new figure.
--
-- They are statement triggers with a transition table: a 1,344-line insert in
-- the seed recomputes each booking once, not once per ticket. The transition
-- table is called "changed" in all five, which is what lets one function serve
-- both tables and all three kinds of change.
--
-- The DELETE triggers were added after a test on a two-line booking showed
-- that removing one line left the total at the price of both (test 46).
--
-- The function is SECURITY DEFINER: a box-office clerk who redeems a promo
-- code may not write booking totals himself (05_security.sql), so the
-- trigger writes the new total with its owner's rights.
CREATE FUNCTION ticket.trg_booking_total() RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = ticket, pg_temp
AS $$
BEGIN
    UPDATE ticket.booking
    SET total_amount = ticket.booking_total(booking_id)
    WHERE booking_id IN (SELECT booking_id FROM changed);
    RETURN NULL;
END;
$$;

CREATE TRIGGER booking_line_total_ai AFTER INSERT ON ticket.booking_line
REFERENCING NEW TABLE AS changed
FOR EACH STATEMENT EXECUTE FUNCTION ticket.trg_booking_total();

CREATE TRIGGER booking_line_total_au AFTER UPDATE ON ticket.booking_line
REFERENCING NEW TABLE AS changed
FOR EACH STATEMENT EXECUTE FUNCTION ticket.trg_booking_total();

CREATE TRIGGER booking_line_total_ad AFTER DELETE ON ticket.booking_line
REFERENCING OLD TABLE AS changed
FOR EACH STATEMENT EXECUTE FUNCTION ticket.trg_booking_total();

-- a promo code is redeemed after the lines exist, so the discount reaches the
-- total at that moment (BR5 and BR9 together), and leaves it if taken back
CREATE TRIGGER redemption_total_ai AFTER INSERT ON ticket.promo_redemption
REFERENCING NEW TABLE AS changed
FOR EACH STATEMENT EXECUTE FUNCTION ticket.trg_booking_total();

CREATE TRIGGER redemption_total_ad AFTER DELETE ON ticket.promo_redemption
REFERENCING OLD TABLE AS changed
FOR EACH STATEMENT EXECUTE FUNCTION ticket.trg_booking_total();


-- ============================================================ 4. audit log
-- BR11: every change to a price-list price and to an organizer's contract
-- terms is written here with the old value, the new value, the user and the
-- time. One function serves both tables; to_jsonb gives the row as it was.
CREATE FUNCTION ticket.trg_audit() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_TABLE_NAME = 'price_list' THEN
        IF NEW.price IS NOT DISTINCT FROM OLD.price THEN
            RETURN NEW;
        END IF;
        INSERT INTO ticket.audit_log (table_name, row_key, old_value, new_value)
        VALUES ('price_list',
                'performance ' || OLD.performance_id || ', category ' || OLD.category_id,
                jsonb_build_object('price', OLD.price),
                jsonb_build_object('price', NEW.price));
    ELSE
        IF NEW.commission_rate IS NOT DISTINCT FROM OLD.commission_rate
           AND NEW.contract_fee IS NOT DISTINCT FROM OLD.contract_fee THEN
            RETURN NEW;
        END IF;
        INSERT INTO ticket.audit_log (table_name, row_key, old_value, new_value)
        VALUES ('organizer',
                'organizer ' || OLD.organizer_id,
                jsonb_build_object('commission_rate', OLD.commission_rate,
                                   'contract_fee',    OLD.contract_fee),
                jsonb_build_object('commission_rate', NEW.commission_rate,
                                   'contract_fee',    NEW.contract_fee));
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER price_list_audit_au
AFTER UPDATE ON ticket.price_list
FOR EACH ROW EXECUTE FUNCTION ticket.trg_audit();

CREATE TRIGGER organizer_audit_au
AFTER UPDATE ON ticket.organizer
FOR EACH ROW EXECUTE FUNCTION ticket.trg_audit();


-- ===================================================== 5. promo redemption
-- BR5: a code can be redeemed only inside its validity period and at most
-- max_redemptions times, counted over its redemption rows. The count comes
-- from promo_uses_left() in 02_functions.sql. A BEFORE ROW trigger sees the
-- rows inserted earlier by the same statement, so a multi-row insert is
-- counted correctly too.
--
-- Under READ COMMITTED two sessions can both count, both see one use left
-- and both insert - the write skew of the concurrency experiments. That is a
-- property of the isolation level, not a bug in this trigger, and it is shown
-- and fixed there with SERIALIZABLE.
CREATE FUNCTION ticket.trg_promo_check() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    pc ticket.promo_code;
BEGIN
    SELECT * INTO pc FROM ticket.promo_code WHERE promo_code_id = NEW.promo_code_id;

    IF NEW.redeemed_at::date NOT BETWEEN pc.valid_from AND pc.valid_to THEN
        RAISE EXCEPTION 'promo code % is valid from % to %, not on %',
            pc.code, pc.valid_from, pc.valid_to, NEW.redeemed_at::date;
    END IF;

    IF ticket.promo_uses_left(NEW.promo_code_id) <= 0 THEN
        RAISE EXCEPTION 'promo code % is used up: % of % redemptions taken',
            pc.code, pc.max_redemptions, pc.max_redemptions;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER redemption_check_bi
BEFORE INSERT ON ticket.promo_redemption
FOR EACH ROW EXECUTE FUNCTION ticket.trg_promo_check();


-- ============================================================= 6. payments
-- BR9, second half: the payments of a booking never add up to more than its
-- total. Paying exactly the total, in one go or in parts, is fine.
--
-- Two payments for the same booking at the very same moment could both pass
-- this check under READ COMMITTED: the same pattern as the promo-code write
-- skew of the concurrency experiments.
CREATE FUNCTION ticket.trg_payment_check() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_total numeric;
    v_paid  numeric;
BEGIN
    SELECT total_amount INTO v_total FROM ticket.booking WHERE booking_id = NEW.booking_id;
    SELECT coalesce(sum(amount), 0) INTO v_paid FROM ticket.payment WHERE booking_id = NEW.booking_id;

    IF v_paid + NEW.amount > v_total THEN
        RAISE EXCEPTION 'booking % has a total of % and % is paid already; a payment of % would exceed the total',
            NEW.booking_id, v_total, v_paid, NEW.amount;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER payment_check_bi
BEFORE INSERT ON ticket.payment
FOR EACH ROW EXECUTE FUNCTION ticket.trg_payment_check();


-- ============================================================== 7. refunds
-- BR8: a booking may be refunded in several parts, but its refunds never add
-- up to more than was paid for it. A refund belongs to one payment, and the
-- comparison is over all payments and refunds of that payment's booking.
CREATE FUNCTION ticket.trg_refund_check() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_booking  int;
    v_paid     numeric;
    v_refunded numeric;
BEGIN
    SELECT booking_id INTO v_booking FROM ticket.payment WHERE payment_id = NEW.payment_id;
    SELECT coalesce(sum(amount), 0) INTO v_paid FROM ticket.payment WHERE booking_id = v_booking;
    SELECT coalesce(sum(r.amount), 0) INTO v_refunded
    FROM ticket.refund r JOIN ticket.payment p ON p.payment_id = r.payment_id
    WHERE p.booking_id = v_booking;

    IF v_refunded + NEW.amount > v_paid THEN
        RAISE EXCEPTION 'booking % was paid % and % is refunded already; a refund of % would exceed what was paid',
            v_booking, v_paid, v_refunded, NEW.amount;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER refund_check_bi
BEFORE INSERT ON ticket.refund
FOR EACH ROW EXECUTE FUNCTION ticket.trg_refund_check();
