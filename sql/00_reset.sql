-- 00_reset.sql — drops ONLY this project's schema and roles.
-- Safe to run on a database that holds other work.
--
-- Roles belong to the whole PostgreSQL server, not to one database. If another
-- database on the same server still grants something to one of these roles,
-- DROP ROLE fails; the role is then kept, and 05_security.sql reuses it.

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
            EXECUTE format('DROP OWNED BY %I', r);   -- what it has in this database
            BEGIN
                EXECUTE format('DROP ROLE %I', r);
            EXCEPTION WHEN dependent_objects_still_exist THEN
                RAISE NOTICE 'role % is still used by another database; keeping it', r;
            END;
        END IF;
    END LOOP;
END $$;
