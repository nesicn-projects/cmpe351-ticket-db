-- 05_security.sql — roles, privileges and row-level security.
--
-- Seven NOLOGIN group roles carry the privileges. A person logs in with a
-- LOGIN user of their own that is a member of one of them; clerk_demo and
-- door_demo are the two demo logins. Everything starts closed, and every
-- right below is given on purpose:
--
--   ticket_admin       reads, writes and runs everything; may add to the audit
--                      log but never change or delete it
--   box_office_clerk   sells: customers, bookings, promo codes, payments,
--                      refunds, and the procedures hold_seats, confirm_booking,
--                      move_booking and cancel_booking
--   door_staff         sees the bookings of its own venue only (row-level
--                      security) and the seat map, and checks tickets in with
--                      check_in_ticket
--   event_planner      plans events, performances, prices and usher assignments
--   finance_officer    registers organizers, reads and changes their contract
--                      terms (BR12), reads bookings and payments, records refunds
--   marketing_officer  creates and edits promo codes, reads sales figures
--   auditor            reads everything except the contract terms, changes nothing
--
-- Nobody but ticket_admin writes seat_status, seat_status_history or
-- performance.seats_remaining: the clerks change seats only through the
-- procedures, which are SECURITY DEFINER (02_functions.sql).
--
-- The script runs as the superuser who runs build.sh, after every table,
-- view and routine exists.

SET search_path = ticket, public;


-- ==================================================================== roles
-- 00_reset.sql may have kept a role that another database still uses, so
-- each role is created only if it is not there yet.
DO $$
DECLARE
    r text;
BEGIN
    FOREACH r IN ARRAY ARRAY['ticket_admin', 'box_office_clerk', 'door_staff', 'event_planner',
                             'finance_officer', 'marketing_officer', 'auditor']
    LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('CREATE ROLE %I NOLOGIN', r);
        END IF;
    END LOOP;

    -- the two demo logins; the password is for the demo only
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'clerk_demo') THEN
        CREATE ROLE clerk_demo LOGIN PASSWORD 'demo';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'door_demo') THEN
        CREATE ROLE door_demo LOGIN PASSWORD 'demo';
    END IF;
END $$;

GRANT box_office_clerk TO clerk_demo;
GRANT door_staff       TO door_demo;


-- ======================================================== closed by default
-- PUBLIC gets nothing on a new schema or table, but it may execute every new
-- function and procedure. Both are closed explicitly.
REVOKE ALL ON SCHEMA ticket FROM PUBLIC;
REVOKE EXECUTE ON ALL ROUTINES IN SCHEMA ticket FROM PUBLIC;

GRANT USAGE ON SCHEMA ticket
    TO ticket_admin, box_office_clerk, door_staff, event_planner,
       finance_officer, marketing_officer, auditor;

-- reference data: what plays where and at what price
GRANT SELECT ON venue, hall, ticket_category, section, seat, event, performance, price_list
    TO box_office_clerk, door_staff, event_planner, finance_officer, marketing_officer;

-- BR12: who the organizers are, without the contract terms, is for everyone
GRANT SELECT ON v_organizer_directory
    TO box_office_clerk, door_staff, event_planner, finance_officer, marketing_officer;


-- ============================================================= ticket_admin
GRANT ALL ON ALL TABLES IN SCHEMA ticket TO ticket_admin;
GRANT EXECUTE ON ALL ROUTINES IN SCHEMA ticket TO ticket_admin;
-- BR11: what the log recorded stays recorded, even for the administrator
REVOKE UPDATE, DELETE, TRUNCATE ON audit_log FROM ticket_admin;


-- ========================================================= box_office_clerk
-- A sale: register the customer, create the booking, hold and confirm the
-- seats through the procedures, redeem a promo code, take the payment; and
-- the way back, cancel_booking and a refund. The triggers check BR5, BR8 and
-- BR9 on the clerk's inserts and write the total.
GRANT SELECT, INSERT ON customer, booking, promo_redemption, payment, refund TO box_office_clerk;
GRANT SELECT ON booking_line, seat_status, promo_code TO box_office_clerk;
GRANT SELECT ON v_seat_availability, v_open_bookings, v_booking_balance TO box_office_clerk;
GRANT EXECUTE ON FUNCTION seat_map(int), seat_label(int), booking_total(int),
                          booking_amounts(int), promo_uses_left(int)
    TO box_office_clerk;
GRANT EXECUTE ON PROCEDURE hold_seats(int, int[]), confirm_booking(int),
                           move_booking(int, int, int[]), cancel_booking(int)
    TO box_office_clerk;


-- =============================================================== door_staff
-- check_in_ticket writes check_in and the booking status for them. The two
-- staff columns are what the row-level security policy below reads.
GRANT SELECT ON booking, seat_status TO door_staff;
GRANT SELECT (venue_id, login_name) ON staff TO door_staff;
GRANT EXECUTE ON FUNCTION seat_map(int), seat_label(int) TO door_staff;
GRANT EXECUTE ON PROCEDURE check_in_ticket(int, int, text) TO door_staff;


-- ============================================================ event_planner
-- seats_remaining is in neither column list: only the seat trigger writes it
-- (BR1, BR6). Opening the seat map of a new performance means inserting its
-- seat history, which is left to ticket_admin.
GRANT INSERT, UPDATE ON event, price_list TO event_planner;
GRANT INSERT (event_id, hall_id, starts_at, ends_at),
      UPDATE (starts_at, ends_at, perf_status) ON performance TO event_planner;
GRANT SELECT, INSERT, UPDATE, DELETE ON usher_assignment TO event_planner;
GRANT SELECT ON staff, v_seat_availability TO event_planner;
-- a price change is written to the audit log in the planner's name (BR11)
GRANT INSERT ON audit_log TO event_planner;


-- ========================================================== finance_officer
-- BR12: one of the two roles that may read the contract terms. So it is also
-- finance that registers a new organizer, whose terms are part of the row,
-- and changes the terms later (the change is audited in its name).
GRANT SELECT, INSERT, UPDATE (commission_rate, contract_fee) ON organizer TO finance_officer;
GRANT INSERT ON audit_log TO finance_officer;
GRANT SELECT ON booking, booking_line, payment, refund, promo_code, promo_redemption
    TO finance_officer;
GRANT INSERT ON refund TO finance_officer;
GRANT SELECT ON v_booking_balance, v_monthly_sales TO finance_officer;
GRANT EXECUTE ON FUNCTION booking_total(int), booking_amounts(int) TO finance_officer;


-- ======================================================== marketing_officer
GRANT SELECT, INSERT, UPDATE ON promo_code TO marketing_officer;
GRANT SELECT ON promo_redemption, v_monthly_sales, v_seat_availability TO marketing_officer;
GRANT EXECUTE ON FUNCTION promo_uses_left(int) TO marketing_officer;


-- ================================================================== auditor
-- Every table and view, read only. BR12 keeps the contract terms away from it
-- in both places they appear: organizer is granted without its two columns,
-- and the audit log's organizer rows are hidden by a policy below.
GRANT SELECT ON ALL TABLES IN SCHEMA ticket TO auditor;
REVOKE SELECT ON organizer FROM auditor;
GRANT SELECT (organizer_id, name, organizer_kind, email, contract_year) ON organizer TO auditor;
GRANT EXECUTE ON FUNCTION seat_map(int), seat_label(int), booking_total(int),
                          booking_amounts(int), promo_uses_left(int)
    TO auditor;


-- ======================================================= row-level security
-- With row-level security on, a role sees no row of the table unless a policy
-- lets it. The table owner (who ran build.sh) is not affected.
--
-- Bonus: door staff see only the bookings of performances at their own venue.
-- staff.login_name ties the user who logged in (session_user) to a staff row,
-- and its venue_id is compared with the venue of the booking's hall.
-- check_in_ticket runs as its owner, so the policy does not filter it; it
-- makes the same venue check itself.
ALTER TABLE booking ENABLE ROW LEVEL SECURITY;

CREATE POLICY booking_all ON booking
    TO ticket_admin, box_office_clerk, finance_officer, auditor
    USING (true) WITH CHECK (true);

CREATE POLICY booking_own_venue ON booking FOR SELECT
    TO door_staff
    USING (EXISTS (SELECT 1
                   FROM performance p
                   JOIN hall h  ON h.hall_id = p.hall_id
                   JOIN staff s ON s.venue_id = h.venue_id
                   WHERE p.performance_id = booking.performance_id
                     AND s.login_name = session_user));

-- BR12: the organizer rows of the audit log carry the old and new contract
-- terms, so the auditor reads every row but those.
ALTER TABLE audit_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY audit_log_all ON audit_log
    TO ticket_admin, event_planner, finance_officer
    USING (true) WITH CHECK (true);

CREATE POLICY audit_log_auditor ON audit_log FOR SELECT
    TO auditor
    USING (table_name <> 'organizer');
