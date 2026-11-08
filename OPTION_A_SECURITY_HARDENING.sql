-- OPTION A: narrowly scoped financial-table security hardening
-- Target: public.daily_closings and public.closing_corrections only
-- Purpose:
--   1. Remove direct API-role writes (including TRUNCATE).
--   2. Preserve authenticated SELECT, governed by the existing RLS policies.
--   3. Require a transaction-scoped correction authorization token for EVERY
--      UPDATE to daily_closings, not only rows whose OLD.status = 'approved'.
--
-- This migration does not change financial data, table structures, RPC
-- signatures, existing RLS policies, payment permissions, or staff permissions.

BEGIN;

-- 1. Remove direct table privileges from API roles and PUBLIC.
REVOKE ALL PRIVILEGES
ON TABLE public.daily_closings, public.closing_corrections
FROM PUBLIC, anon, authenticated;

-- 2. Restore read-only access for authenticated users.
-- Existing RLS policies continue to determine which rows they can read.
GRANT SELECT
ON TABLE public.daily_closings, public.closing_corrections
TO authenticated;

-- 3. Require a valid transaction-scoped authorization token for every
--    UPDATE to a daily closing. apply_closing_correction() registers tokens
--    for the target closing and all subsequent closings before updating them.
CREATE OR REPLACE FUNCTION public.fn_protect_closing_immutability()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_is_authorized BOOLEAN := false;
BEGIN
  SELECT EXISTS (
    SELECT 1
    FROM internal.closing_correction_authorizations
    WHERE xact_id = pg_current_xact_id()::text
      AND closing_id = OLD.id
  )
  INTO v_is_authorized;

  IF NOT v_is_authorized THEN
    RAISE EXCEPTION
      'Immutability violation: Daily closing % cannot be modified without formal superuser correction authorization.',
      OLD.id
      USING ERRCODE = '22023';
  END IF;

  -- Closing ownership and business date remain immutable, even during
  -- an authorized correction.
  IF (
    OLD.staff_id IS DISTINCT FROM NEW.staff_id
    OR OLD.business_date IS DISTINCT FROM NEW.business_date
  ) THEN
    RAISE EXCEPTION
      'Structural immutability violation: Closing ownership and business date cannot be modified.'
      USING ERRCODE = '22023';
  END IF;

  RETURN NEW;
END;
$function$;

-- 4. Fail the transaction if the intended privilege state was not achieved.
DO $verification$
BEGIN
  IF has_table_privilege('anon', 'public.daily_closings', 'SELECT')
     OR has_table_privilege('anon', 'public.closing_corrections', 'SELECT')
     OR has_table_privilege('anon', 'public.daily_closings', 'INSERT')
     OR has_table_privilege('anon', 'public.daily_closings', 'UPDATE')
     OR has_table_privilege('anon', 'public.daily_closings', 'DELETE')
     OR has_table_privilege('anon', 'public.daily_closings', 'TRUNCATE')
     OR has_table_privilege('anon', 'public.closing_corrections', 'INSERT')
     OR has_table_privilege('anon', 'public.closing_corrections', 'UPDATE')
     OR has_table_privilege('anon', 'public.closing_corrections', 'DELETE')
     OR has_table_privilege('anon', 'public.closing_corrections', 'TRUNCATE') THEN
    RAISE EXCEPTION 'Security hardening verification failed: anon retains a prohibited privilege.';
  END IF;

  IF NOT has_table_privilege('authenticated', 'public.daily_closings', 'SELECT')
     OR NOT has_table_privilege('authenticated', 'public.closing_corrections', 'SELECT') THEN
    RAISE EXCEPTION 'Security hardening verification failed: authenticated SELECT was not preserved.';
  END IF;

  IF has_table_privilege('authenticated', 'public.daily_closings', 'INSERT')
     OR has_table_privilege('authenticated', 'public.daily_closings', 'UPDATE')
     OR has_table_privilege('authenticated', 'public.daily_closings', 'DELETE')
     OR has_table_privilege('authenticated', 'public.daily_closings', 'TRUNCATE')
     OR has_table_privilege('authenticated', 'public.closing_corrections', 'INSERT')
     OR has_table_privilege('authenticated', 'public.closing_corrections', 'UPDATE')
     OR has_table_privilege('authenticated', 'public.closing_corrections', 'DELETE')
     OR has_table_privilege('authenticated', 'public.closing_corrections', 'TRUNCATE') THEN
    RAISE EXCEPTION 'Security hardening verification failed: authenticated retains a prohibited write privilege.';
  END IF;
END;
$verification$;

COMMIT;
