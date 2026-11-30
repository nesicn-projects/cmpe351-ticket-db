-- 00_reset.sql — drops ONLY this project's schema and roles.
-- Safe to run on a database that holds other work.

DROP SCHEMA IF EXISTS ticket CASCADE;

DO $$
DECLARE
    r text;
BEGIN
    FOREACH r IN ARRAY ARRAY['ticket_admin', 'box_office_clerk', 'door_staff',
                             'event_planner', 'finance_officer', 'marketing_officer',
                             'auditor', 'clerk_demo', 'door_demo']
    LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('DROP OWNED BY %I', r);
            EXECUTE format('DROP ROLE %I', r);
        END IF;
    END LOOP;
END $$;
