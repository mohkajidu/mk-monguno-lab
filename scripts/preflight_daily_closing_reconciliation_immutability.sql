-- =============================================================================
-- MK MONGUNO MEDICAL DIAGNOSTIC LABORATORY
-- PRODUCTION READ-ONLY PREFLIGHT QUERY: RECONCILIATION IMMUTABILITY HARDENING
-- Target: Supabase Project xwgklvagvbszvhfnaayl
-- Purpose: Read-only inspection of routines, triggers, and authorization tables
--          prior to applying 20261118000000_fix_daily_closing_reconciliation_immutability.sql.
-- =============================================================================

DO $$
BEGIN
    RAISE NOTICE '================================================================================';
    RAISE NOTICE 'MK MONGUNO LAB — PREFLIGHT INSPECTION: RECONCILIATION IMMUTABILITY FIX';
    RAISE NOTICE 'DATABASE: % | CURRENT USER: % | TIMESTAMP: %', current_database(), current_user, now();
    RAISE NOTICE '================================================================================';
END $$;

-- 1. Project Identity & Active Superuser Check
SELECT
    '1. ENVIRONMENT & DOMAIN' AS check_item,
    current_database() AS database_name,
    (SELECT lab_name FROM public.lab_settings WHERE id = 'default') AS lab_name,
    (SELECT email FROM public.staff_profiles WHERE role = 'superuser' AND is_active = true LIMIT 1) AS active_superuser,
    (SELECT count(*) FROM public.staff_profiles WHERE is_active = true) AS active_staff_count;

-- 2. Migration Ledger Status Check
SELECT
    '2. MIGRATION LEDGER' AS check_item,
    version,
    CASE 
        WHEN version = '20261110105043' THEN 'LATEST_APPLIED (remove_transfer_verification_sidecar)'
        WHEN version = '20261118000000' THEN 'ALREADY_APPLIED'
        ELSE 'HISTORICAL'
    END AS status
FROM supabase_migrations.schema_migrations
ORDER BY version DESC
LIMIT 5;

-- 3. Routine Inspection: Existing reconcile_daily_closing & verify_daily_closing
SELECT
    '3. ROUTINES' AS check_item,
    routine_name,
    routine_type,
    security_type,
    data_type AS return_type
FROM information_schema.routines
WHERE routine_schema = 'public'
  AND routine_name IN ('reconcile_daily_closing', 'verify_daily_closing')
ORDER BY routine_name;

-- 4. Trigger & Immutability Trigger Inspection
SELECT
    '4. IMMUTABILITY TRIGGER' AS check_item,
    t.tgname AS trigger_name,
    c.relname AS table_name,
    p.proname AS trigger_function,
    CASE t.tgenabled
        WHEN 'O' THEN 'ENABLED'
        WHEN 'D' THEN 'DISABLED'
        WHEN 'A' THEN 'ALWAYS'
        WHEN 'R' THEN 'REPLICA'
    END AS trigger_status
FROM pg_trigger t
JOIN pg_class c ON t.tgrelid = c.oid
JOIN pg_namespace n ON c.relnamespace = n.oid
JOIN pg_proc p ON t.tgfoid = p.oid
WHERE n.nspname = 'public'
  AND c.relname = 'daily_closings'
  AND t.tgname = 'trg_daily_closings_protect_immutability';

-- 5. Authorization & Idempotency Tables Check
SELECT
    '5. INTERNAL AUTHORIZATION TABLES' AS check_item,
    'internal.closing_correction_authorizations' AS table_name,
    to_regclass('internal.closing_correction_authorizations') IS NOT NULL AS table_exists,
    (SELECT count(*) FROM internal.closing_correction_authorizations) AS live_token_count,
    CASE 
        WHEN (SELECT count(*) FROM internal.closing_correction_authorizations) = 0 THEN 'PASS (Clean at rest)'
        ELSE 'WARNING (Tokens present)'
    END AS readiness;

-- 6. Current Daily Closings Status Distribution
SELECT
    '6. DAILY CLOSINGS INVENTORY' AS check_item,
    status,
    count(*) AS count,
    min(business_date) AS earliest_date,
    max(business_date) AS latest_date
FROM public.daily_closings
GROUP BY status
ORDER BY status;

