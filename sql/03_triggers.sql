-- 03_triggers.sql — the four triggers the scenario requires.
--
--   1. seat_status_history insert  -> maintain seat_status and seats_remaining,
--                                     and refuse a move the current state does
--                                     not allow                      (BR1, BR6)
--   2. booking status update       -> refuse an invalid transition        (BR3)
--   3. booking_line insert         -> fill the price from the price list and
--                                     keep the booking total correct  (BR4, BR9)
--   4. price_list / organizer      -> write the old and new value to the audit
--                                     log as jsonb                        (BR11)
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

-- The total is recomputed from scratch after every change to the lines, which
-- is the same arithmetic query 8 checks. A statement-level trigger is enough
-- here and runs once for a multi-row insert instead of once per ticket.
CREATE FUNCTION ticket.trg_booking_total() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE ticket.booking b
    SET total_amount = round((round(l.net
                                    - round(l.net * coalesce(pc.discount_pct, 0) / 100, 2)
                                    + 10.00 * l.tickets, 2)) * 1.20, 2)
    FROM (SELECT booking_id, count(*) AS tickets, sum(unit_price) AS net
          FROM ticket.booking_line GROUP BY booking_id) l
    LEFT JOIN ticket.promo_redemption r USING (booking_id)
    LEFT JOIN ticket.promo_code pc USING (promo_code_id)
    WHERE b.booking_id = l.booking_id
      AND b.booking_id IN (SELECT booking_id FROM changed);
    RETURN NULL;
END;
$$;

CREATE TRIGGER booking_line_total_ai
AFTER INSERT ON ticket.booking_line
REFERENCING NEW TABLE AS changed
FOR EACH STATEMENT EXECUTE FUNCTION ticket.trg_booking_total();

CREATE TRIGGER booking_line_total_au
AFTER UPDATE ON ticket.booking_line
REFERENCING NEW TABLE AS changed
FOR EACH STATEMENT EXECUTE FUNCTION ticket.trg_booking_total();

-- A promo code is redeemed after the lines exist, so the discount has to be
-- applied to the total at that moment too (BR5 and BR9 together).
CREATE FUNCTION ticket.trg_redemption_total() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE ticket.booking b
    SET total_amount = round((round(l.net
                                    - round(l.net * pc.discount_pct / 100, 2)
                                    + 10.00 * l.tickets, 2)) * 1.20, 2)
    FROM (SELECT booking_id, count(*) AS tickets, sum(unit_price) AS net
          FROM ticket.booking_line WHERE booking_id = NEW.booking_id
          GROUP BY booking_id) l,
         ticket.promo_code pc
    WHERE b.booking_id = NEW.booking_id
      AND l.booking_id = NEW.booking_id
      AND pc.promo_code_id = NEW.promo_code_id;
    RETURN NULL;
END;
$$;

CREATE TRIGGER redemption_total_ai
AFTER INSERT ON ticket.promo_redemption
FOR EACH ROW EXECUTE FUNCTION ticket.trg_redemption_total();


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
