-- 01 Schema and roles for the reporting layer (ADR-006).
-- Creates nothing in the clinical schema and changes none of its privileges.
-- Re-runnable: drops and recreates the reporting schema (this erases provider history,
-- so it is only for a full rebuild; the nightly job is reporting.refresh()). Run it through
-- scripts/rebuild.sh, which refuses if tracked provider moves would be lost.

-- --- Roles -------------------------------------------------------------------
-- reporting_owner : owns the reporting schema and runs the refresh. Reads clinical
--                   through the built-in pg_read_all_data role, so no GRANT is ever
--                   issued on a clinical table.
-- reporting_reader: what analysts and dashboards use; can only read reporting.
DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'reporting_owner') THEN
        CREATE ROLE reporting_owner NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'reporting_reader') THEN
        CREATE ROLE reporting_reader NOLOGIN;
    END IF;
END
$$;

GRANT pg_read_all_data TO reporting_owner;

-- --- Schema ------------------------------------------------------------------
DROP SCHEMA IF EXISTS reporting CASCADE;
CREATE SCHEMA reporting AUTHORIZATION reporting_owner;

-- Readers see every table and view the owner creates, now and later.
GRANT USAGE ON SCHEMA reporting TO reporting_reader;
ALTER DEFAULT PRIVILEGES FOR ROLE reporting_owner IN SCHEMA reporting
    GRANT SELECT ON TABLES TO reporting_reader;
