-- =============================================================================
-- Script: scripts/verify_production_schema_and_immutability.sql
-- Description:
--   READ-ONLY Production Schema & Ledger Immutability Verification Preflight.
--   Executes ZERO mutations, ZERO updates, and ZERO deletions.
--   Provides definitive evidence for:
--     1. public.patients.created_by nullability, default, and foreign keys
--     2. public.payments column nullability, foreign keys, triggers, and immutability rules
--     3. Authentic payment notes inspection (confirming zero PII)
--     4. Active triggers and enabled states across clinical and financial tables
--     5. Trigger function source code via pg_get_functiondef() to confirm trigger logic
--     6. Explicit Table RLS status (relrowsecurity, relforcerowsecurity) and policies
--     7. Payment triggers vs foreign-key ON DELETE SET NULL cascade compatibility
--     8. Migration history and timestamp sequencing (supabase_migrations.schema_migrations)
--     9. Authentic payment records and notes inspection (confirming zero PII)
--    10. Authentic daily closings (actual 19-column production schema)
--    11. Security audit: trigger function owner, authorizations table privileges, execution roles, and grants to PUBLIC/anon/authenticated
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. INSPECT public.patients COLUMN DEFINITIONS (created_by focus)
-- -----------------------------------------------------------------------------
SELECT 
    table_schema,
    table_name,
    column_name,
    data_type,
    is_nullable,
    column_default
FROM information_schema.columns
WHERE table_schema = 'public' 
  AND table_name = 'patients'
ORDER BY ordinal_position;

-- -----------------------------------------------------------------------------
-- 2. INSPECT public.patients CONSTRAINTS & FOREIGN KEYS
-- -----------------------------------------------------------------------------
SELECT
    tc.constraint_name,
    tc.constraint_type,
    kcu.column_name,
    ccu.table_name AS foreign_table_name,
    ccu.column_name AS foreign_column_name,
    rc.update_rule,
    rc.delete_rule
FROM information_schema.table_constraints AS tc
JOIN information_schema.key_column_usage AS kcu
  ON tc.constraint_name = kcu.constraint_name
  AND tc.table_schema = kcu.table_schema
LEFT JOIN information_schema.referential_constraints AS rc
  ON tc.constraint_name = rc.constraint_name
LEFT JOIN information_schema.constraint_column_usage AS ccu
  ON rc.unique_constraint_name = ccu.constraint_name
WHERE tc.table_schema = 'public'
  AND tc.table_name = 'patients'
ORDER BY tc.constraint_type, tc.constraint_name;

-- -----------------------------------------------------------------------------
-- 3. INSPECT public.payments COLUMN DEFINITIONS (nullability focus)
-- -----------------------------------------------------------------------------
SELECT 
    table_schema,
    table_name,
    column_name,
    data_type,
    is_nullable,
    column_default
FROM information_schema.columns
WHERE table_schema = 'public' 
  AND table_name = 'payments'
ORDER BY ordinal_position;

-- -----------------------------------------------------------------------------
-- 4. INSPECT public.payments CONSTRAINTS & REFERENTIAL ACTIONS
-- -----------------------------------------------------------------------------
SELECT
    tc.constraint_name,
    tc.constraint_type,
    kcu.column_name,
    ccu.table_name AS foreign_table_name,
    ccu.column_name AS foreign_column_name,
    rc.update_rule,
    rc.delete_rule
FROM information_schema.table_constraints AS tc
JOIN information_schema.key_column_usage AS kcu
  ON tc.constraint_name = kcu.constraint_name
  AND tc.table_schema = kcu.table_schema
LEFT JOIN information_schema.referential_constraints AS rc
  ON tc.constraint_name = rc.constraint_name
LEFT JOIN information_schema.constraint_column_usage AS ccu
  ON rc.unique_constraint_name = ccu.constraint_name
WHERE tc.table_schema = 'public'
  AND tc.table_name = 'payments'
ORDER BY tc.constraint_type, tc.constraint_name;

-- -----------------------------------------------------------------------------
-- 5. INSPECT ALL TRIGGERS ON CLINICAL & FINANCIAL TABLES (IMMUTABILITY & PROTECTIONS)
-- -----------------------------------------------------------------------------
SELECT
    c.relname AS table_name,
    t.tgname AS trigger_name,
    CASE t.tgenabled
        WHEN 'O' THEN 'Enabled (Origin & Local)'
        WHEN 'D' THEN 'Disabled'
        WHEN 'A' THEN 'Always Enabled'
        WHEN 'R' THEN 'Enabled in Replica'
        ELSE t.tgenabled::text
    END AS trigger_enabled_status,
    p.proname AS trigger_function,
    CASE 
        WHEN (t.tgtype & 2) = 2 THEN 'BEFORE'
        WHEN (t.tgtype & 64) = 64 THEN 'INSTEAD OF'
        ELSE 'AFTER'
    END AS trigger_timing,
    CASE 
        WHEN (t.tgtype & 4) = 4 THEN 'INSERT'
        WHEN (t.tgtype & 8) = 8 THEN 'DELETE'
        WHEN (t.tgtype & 16) = 16 THEN 'UPDATE'
        WHEN (t.tgtype & 20) = 20 THEN 'INSERT OR UPDATE'
        ELSE t.tgtype::text
    END AS trigger_events
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_proc p ON p.oid = t.tgfoid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('payments', 'patients', 'patient_visits', 'transfer_verifications', 'daily_closings')
  AND NOT t.tgisinternal
ORDER BY c.relname, t.tgname;

-- -----------------------------------------------------------------------------
-- 5b. INSPECT EXACT TRIGGER FUNCTION DEFINITIONS VIA pg_get_functiondef()
-- -----------------------------------------------------------------------------
SELECT
    c.relname AS table_name,
    t.tgname AS trigger_name,
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS function_definition
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_proc p ON p.oid = t.tgfoid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('payments', 'patients', 'patient_visits', 'transfer_verifications', 'daily_closings')
  AND NOT t.tgisinternal
ORDER BY c.relname, t.tgname;

-- -----------------------------------------------------------------------------
-- 6. INSPECT TABLE ROW LEVEL SECURITY (RLS) STATUS & FORCE STATUS
-- -----------------------------------------------------------------------------
SELECT
    c.relname AS table_name,
    c.relrowsecurity AS rls_enabled,
    c.relforcerowsecurity AS rls_forced_for_owner
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('payments', 'patients', 'patient_visits', 'transfer_verifications', 'daily_closings')
ORDER BY c.relname;

-- -----------------------------------------------------------------------------
-- 6b. INSPECT ROW LEVEL SECURITY POLICIES (PAYMENTS, PATIENTS & FINANCIAL TABLES)
-- -----------------------------------------------------------------------------
SELECT
    schemaname,
    tablename,
    policyname,
    permissive,
    roles,
    cmd,
    qual,
    with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('payments', 'patients', 'patient_visits', 'daily_closings', 'transfer_verifications')
ORDER BY tablename, policyname;

-- -----------------------------------------------------------------------------
-- 7. CONFIRM PAYMENT TRIGGER IMMUTABILITY & FOREIGN KEY CASCADE COMPATIBILITY
-- Check whether any trigger on public.payments intercepts or blocks UPDATE
-- when foreign key ON DELETE SET NULL cascades nullify patient_id or visit_id.
-- -----------------------------------------------------------------------------
SELECT
    c.relname AS table_name,
    t.tgname AS trigger_name,
    p.proname AS function_name,
    CASE 
        WHEN (t.tgtype & 16) = 16 OR (t.tgtype & 20) = 20 THEN 'Fires on UPDATE (Inspect source definition for SET NULL checks)'
        ELSE 'Does NOT fire on UPDATE'
    END AS update_firing_behavior,
    pg_get_functiondef(p.oid) AS trigger_code
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_proc p ON p.oid = t.tgfoid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname = 'payments'
  AND NOT t.tgisinternal
ORDER BY t.tgname;

-- -----------------------------------------------------------------------------
-- 7b. EXPLICIT PAYMENT TRIGGER DETACHMENT COMPATIBILITY AUDIT
-- Evaluates whether fn_protect_payment_immutability supports exact-value transaction-authorized
-- detachment, or if it will block the foreign-key cascade during patient deletion.
--
-- Structural conditions verified:
--   1. Authorization lookup bound to current transaction ID and OLD.id
--   2. Expected patient and visit IDs compared against original row values
--   3. DETACH permits only original ID -> NULL
--   4. RESTORE permits only NULL -> exact original ID
--   5. Transaction setting is mandatory whenever an authorization record exists
--   6. Privileged-role check is mandatory whenever an authorization record exists
--   7. Authorization operation is invalidated if either condition fails
--   8. Missing trigger functions produce an explicit INCOMPATIBLE result, not zero rows
--
-- NOTE: This query performs a preliminary structural text-pattern compatibility audit.
-- Definitive semantic approval requires manual review of pg_get_functiondef() output (Section 5b).
-- If any structural condition is absent, reports 'INCOMPATIBLE — DO NOT EXECUTE DELETION'.
-- -----------------------------------------------------------------------------
SELECT
    coalesce(target.function_name, 'fn_protect_payment_immutability') AS trigger_function,
    CASE
        WHEN p.oid IS NULL THEN
            'INCOMPATIBLE — DO NOT EXECUTE DELETION: Trigger function public.fn_protect_payment_immutability() is missing entirely from database'
        WHEN NOT (pg_get_functiondef(p.oid) ~* 'SELECT\s+expected_patient_id,\s*expected_visit_id,\s*permitted_operation[\s\S]+FROM\s+internal\.payment_detachment_authorizations[\s\S]+WHERE\s+xact_id\s*=\s*pg_current_xact_id\(\)::text\s+AND\s+payment_id\s*=\s*OLD\.id') THEN
            'INCOMPATIBLE — DO NOT EXECUTE DELETION: Authorization lookup (expected_patient_id, expected_visit_id, permitted_operation) is not strictly bound to (xact_id = pg_current_xact_id()::text AND payment_id = OLD.id) from internal.payment_detachment_authorizations'
        WHEN NOT (pg_get_functiondef(p.oid) ~* 'OLD\.patient_id\s+IS\s+NOT\s+DISTINCT\s+FROM\s+v_auth_patient_id\s+AND\s+NEW\.patient_id\s+IS\s+NULL') THEN
            'INCOMPATIBLE — DO NOT EXECUTE DELETION: DETACH operation does not strictly require (OLD.patient_id = expected AND NEW.patient_id IS NULL)'
        WHEN NOT (pg_get_functiondef(p.oid) ~* 'OLD\.patient_id\s+IS\s+NULL\s+AND\s+NEW\.patient_id\s+IS\s+NOT\s+DISTINCT\s+FROM\s+v_auth_patient_id') THEN
            'INCOMPATIBLE — DO NOT EXECUTE DELETION: RESTORE operation does not strictly require (OLD.patient_id IS NULL AND NEW.patient_id = expected)'
        WHEN NOT (pg_get_functiondef(p.oid) ~* 'OLD\.visit_id\s+IS\s+NOT\s+DISTINCT\s+FROM\s+v_auth_visit_id\s+AND\s+NEW\.visit_id\s+IS\s+NULL') THEN
            'INCOMPATIBLE — DO NOT EXECUTE DELETION: DETACH operation does not strictly require (OLD.visit_id = expected AND NEW.visit_id IS NULL)'
        WHEN NOT (pg_get_functiondef(p.oid) ~* 'OLD\.visit_id\s+IS\s+NULL\s+AND\s+NEW\.visit_id\s+IS\s+NOT\s+DISTINCT\s+FROM\s+v_auth_visit_id') THEN
            'INCOMPATIBLE — DO NOT EXECUTE DELETION: RESTORE operation does not strictly require (OLD.visit_id IS NULL AND NEW.visit_id = expected)'
        WHEN NOT (pg_get_functiondef(p.oid) ~* 'IF\s+v_auth_op\s+IS\s+NOT\s+NULL\s+THEN[\s\S]+app\.allow_payment_patient_detachment[\s\S]+IS\s+DISTINCT\s+FROM\s+''on''') THEN
            'INCOMPATIBLE — DO NOT EXECUTE DELETION: Mandatory app.allow_payment_patient_detachment transaction setting check is missing'
        WHEN NOT (pg_get_functiondef(p.oid) ~* 'IF\s+v_auth_op\s+IS\s+NOT\s+NULL\s+THEN[\s\S]+(service_role|superuser)[\s\S]+v_auth_op\s*:=\s*NULL') THEN
            'INCOMPATIBLE — DO NOT EXECUTE DELETION: Mandatory privileged-role validation or authorization invalidation is missing'
        ELSE
            'COMPATIBLE: All structural security invariants verified. Preliminary textual compatibility confirmed. Inspect full pg_get_functiondef() output below prior to execution.'
    END AS detachment_compatibility_status,
    CASE
        WHEN p.oid IS NOT NULL
          AND (pg_get_functiondef(p.oid) ~* 'SELECT\s+expected_patient_id,\s*expected_visit_id,\s*permitted_operation[\s\S]+FROM\s+internal\.payment_detachment_authorizations[\s\S]+WHERE\s+xact_id\s*=\s*pg_current_xact_id\(\)::text\s+AND\s+payment_id\s*=\s*OLD\.id')
          AND (pg_get_functiondef(p.oid) ~* 'OLD\.patient_id\s+IS\s+NOT\s+DISTINCT\s+FROM\s+v_auth_patient_id\s+AND\s+NEW\.patient_id\s+IS\s+NULL')
          AND (pg_get_functiondef(p.oid) ~* 'OLD\.patient_id\s+IS\s+NULL\s+AND\s+NEW\.patient_id\s+IS\s+NOT\s+DISTINCT\s+FROM\s+v_auth_patient_id')
          AND (pg_get_functiondef(p.oid) ~* 'OLD\.visit_id\s+IS\s+NOT\s+DISTINCT\s+FROM\s+v_auth_visit_id\s+AND\s+NEW\.visit_id\s+IS\s+NULL')
          AND (pg_get_functiondef(p.oid) ~* 'OLD\.visit_id\s+IS\s+NULL\s+AND\s+NEW\.visit_id\s+IS\s+NOT\s+DISTINCT\s+FROM\s+v_auth_visit_id')
          AND (pg_get_functiondef(p.oid) ~* 'IF\s+v_auth_op\s+IS\s+NOT\s+NULL\s+THEN[\s\S]+app\.allow_payment_patient_detachment[\s\S]+IS\s+DISTINCT\s+FROM\s+''on''')
          AND (pg_get_functiondef(p.oid) ~* 'IF\s+v_auth_op\s+IS\s+NOT\s+NULL\s+THEN[\s\S]+(service_role|superuser)[\s\S]+v_auth_op\s*:=\s*NULL')
        THEN true
        ELSE false
    END AS is_exact_value_detachment_supported,
    'PRELIMINARY TEXTUAL COMPATIBILITY AUDIT: Inspect full pg_get_functiondef() output (Section 5b) for definitive semantic review prior to production deletion approval.' AS review_requirement_notice
FROM (VALUES ('public', 'fn_protect_payment_immutability')) AS target(schema_name, function_name)
LEFT JOIN pg_namespace n ON n.nspname = target.schema_name
LEFT JOIN pg_proc p ON p.pronamespace = n.oid AND p.proname = target.function_name;

-- -----------------------------------------------------------------------------
-- 8. AUDIT SUPABASE MIGRATION HISTORY & TIMESTAMP SEQUENCING
-- Verifies that applied migrations in production match repository sequencing
-- and confirms 20261114000000 will execute in the intended chronological position.
-- Safely verifies relation existence prior to querying to prevent 42P01 errors.
-- -----------------------------------------------------------------------------
SELECT
    n.nspname AS schema_name,
    c.relname AS relation_name,
    CASE 
        WHEN c.oid IS NOT NULL THEN 'PRESENT: Relation exists; see migration audit records below'
        ELSE 'ABSENT: supabase_migrations.schema_migrations relation does not exist in this database (42P01 safely prevented)'
    END AS relation_status
FROM (VALUES ('supabase_migrations', 'schema_migrations')) AS target(schema_name, relation_name)
LEFT JOIN pg_namespace n ON n.nspname = target.schema_name
LEFT JOIN pg_class c ON c.relnamespace = n.oid AND c.relname = target.relation_name;

DO $$
DECLARE
    r RECORD;
    v_table_exists BOOLEAN;
BEGIN
    SELECT to_regclass('supabase_migrations.schema_migrations') IS NOT NULL INTO v_table_exists;
    IF v_table_exists THEN
        RAISE NOTICE '=== SUPABASE MIGRATION HISTORY (RECORD SCAN) ===';
        FOR r IN EXECUTE 'SELECT version, inserted_at FROM supabase_migrations.schema_migrations ORDER BY version ASC' LOOP
            RAISE NOTICE 'Migration: version=%, inserted_at=%', r.version, r.inserted_at;
        END LOOP;
    ELSE
        RAISE NOTICE 'AUDIT NOTICE: supabase_migrations.schema_migrations relation does not exist in this environment. Skipping migration record scan (42P01 prevented).';
    END IF;
END;
$$;

-- -----------------------------------------------------------------------------
-- 9. AUDIT LIVE FINANCIAL LEDGER & AUTHENTIC PAYMENT NOTES (NO PII VERIFICATION)
-- -----------------------------------------------------------------------------
SELECT 
    id,
    receipt_number,
    amount,
    payment_method,
    snapshot_status,
    closing_id,
    notes,
    business_date,
    created_at
FROM public.payments
ORDER BY created_at;

-- -----------------------------------------------------------------------------
-- 10. AUDIT DAILY CLOSINGS AND DISCREPANCIES (ACTUAL 19-COLUMN PRODUCTION SCHEMA)
-- -----------------------------------------------------------------------------
SELECT 
    id,
    staff_id,
    staff_name,
    business_date,
    physical_cash_submitted,
    transfer_amount_submitted,
    expected_cash,
    expected_transfer,
    total_sales,
    total_received,
    difference,
    cash_discrepancy,
    reconciliation_version,
    status,
    reviewed_by,
    reviewer_name,
    reviewed_at,
    review_notes,
    submitted_at
FROM public.daily_closings
ORDER BY business_date, submitted_at;

-- -----------------------------------------------------------------------------
-- 11. READ-ONLY SECURITY AUDIT: FUNCTION OWNER, AUTHORIZATION PRIVILEGES & ROLE GRANTS
-- -----------------------------------------------------------------------------

-- 11a. OWNER OF public.fn_protect_payment_immutability(), SCHEMA USAGE & TABLE SELECT PRIVILEGES
-- Audits function owner role, SECURITY DEFINER status, and verifies that the owner possesses
-- both USAGE on schema internal and SELECT on internal.payment_detachment_authorizations.
SELECT 
    target.schema_name,
    target.function_name,
    r.rolname AS function_owner,
    p.prosecdef AS is_security_definer,
    CASE 
        WHEN p.oid IS NULL THEN 
            'FUNCTION NOT FOUND: public.fn_protect_payment_immutability() not deployed'
        WHEN NOT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'internal') THEN 
            'SCHEMA NOT FOUND: schema internal not deployed (Pending migration)'
        WHEN has_schema_privilege(r.rolname, 'internal', 'USAGE') THEN 
            'GRANTED: Function owner (' || r.rolname || ') has USAGE on schema internal'
        ELSE 
            'DENIED: Function owner (' || r.rolname || ') lacks USAGE on schema internal'
    END AS owner_schema_usage_privilege,
    CASE 
        WHEN p.oid IS NULL THEN 
            'FUNCTION NOT FOUND: public.fn_protect_payment_immutability() not deployed'
        WHEN to_regclass('internal.payment_detachment_authorizations') IS NULL THEN 
            'TABLE NOT FOUND: internal.payment_detachment_authorizations not deployed (Pending migration)'
        WHEN has_table_privilege(r.rolname, 'internal.payment_detachment_authorizations', 'SELECT') THEN 
            'GRANTED: Function owner (' || r.rolname || ') has SELECT privilege on internal.payment_detachment_authorizations'
        ELSE 
            'DENIED: Function owner (' || r.rolname || ') lacks SELECT privilege on internal.payment_detachment_authorizations'
    END AS owner_table_select_privilege,
    CASE
        WHEN p.oid IS NULL THEN 'FUNCTION NOT DEPLOYED'
        WHEN NOT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'internal') THEN 'SCHEMA PENDING MIGRATION'
        WHEN to_regclass('internal.payment_detachment_authorizations') IS NULL THEN 'TABLE PENDING MIGRATION'
        WHEN has_schema_privilege(r.rolname, 'internal', 'USAGE')
         AND has_table_privilege(r.rolname, 'internal.payment_detachment_authorizations', 'SELECT')
        THEN 'VERIFIED: Function owner holds required schema USAGE and table SELECT privileges'
        ELSE 'DEFECT: Function owner missing necessary authorization privileges'
    END AS owner_authorization_readiness
FROM (VALUES ('public', 'fn_protect_payment_immutability')) AS target(schema_name, function_name)
LEFT JOIN pg_namespace n ON n.nspname = target.schema_name
LEFT JOIN pg_proc p ON p.pronamespace = n.oid AND p.proname = target.function_name
LEFT JOIN pg_roles r ON r.oid = p.proowner;

-- 11b. EXECUTION ROLE PRIVILEGE AUDIT & TRANSACTION SUITABILITY
-- Migration 20261114000000 explicitly grants schema internal USAGE and authorization table
-- privileges (SELECT, INSERT, UPDATE, DELETE) to postgres and service_role.
-- Roles suitable to execute scripts/execute_deletion_transaction.sql:
--   - postgres: Primary administrative execution role (superuser / direct admin connection)
--   - service_role: Primary API/service execution role (explicit schema and table grants)
-- Note: supabase_admin is an auxiliary system role; its effective privileges are independently
-- audited below, but it is not an intended execution role configured by the migration.
SELECT 
    target_role.role_name,
    target_role.role_designation,
    CASE 
        WHEN NOT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'internal') THEN 'SCHEMA NOT FOUND'
        WHEN r.oid IS NULL THEN 'ROLE NOT FOUND'
        WHEN r.rolsuper THEN 'SUPERUSER (Bypasses schema check)'
        WHEN has_schema_privilege(target_role.role_name, 'internal', 'USAGE') THEN 'USAGE: YES'
        ELSE 'USAGE: NO'
    END AS schema_internal_usage,
    CASE 
        WHEN to_regclass('internal.payment_detachment_authorizations') IS NULL THEN 'TABLE NOT FOUND'
        WHEN r.oid IS NULL THEN 'ROLE NOT FOUND'
        ELSE (
            SELECT coalesce(string_agg(a.privilege_type, ', ' ORDER BY a.privilege_type), 'NONE')
            FROM pg_class c
            JOIN pg_namespace n ON n.oid = c.relnamespace
            CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
            WHERE n.nspname = 'internal' AND c.relname = 'payment_detachment_authorizations'
              AND a.grantee = r.oid
        )
    END AS explicit_direct_grants,
    CASE 
        WHEN to_regclass('internal.payment_detachment_authorizations') IS NULL THEN 'TABLE NOT FOUND'
        WHEN r.oid IS NULL THEN 'ROLE NOT FOUND'
        WHEN r.rolsuper THEN 'SUPERUSER (Bypasses table check - SELECT, INSERT, UPDATE, DELETE effective)'
        ELSE concat_ws(', ',
            CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'SELECT') THEN 'SELECT: YES' ELSE 'SELECT: NO' END,
            CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'INSERT') THEN 'INSERT: YES' ELSE 'INSERT: NO' END,
            CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'UPDATE') THEN 'UPDATE: YES' ELSE 'UPDATE: NO' END,
            CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'DELETE') THEN 'DELETE: YES' ELSE 'DELETE: NO' END
        )
    END AS effective_table_privileges,
    CASE
        WHEN r.oid IS NULL THEN 'ROLE ABSENT IN CLUSTER'
        WHEN to_regclass('internal.payment_detachment_authorizations') IS NULL THEN 'PENDING MIGRATION 20261114000000'
        WHEN (r.rolsuper OR (
            has_schema_privilege(target_role.role_name, 'internal', 'USAGE')
            AND has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'SELECT')
            AND has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'INSERT')
            AND has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'DELETE')
        )) AND target_role.role_name IN ('postgres', 'service_role')
        THEN 'SUITABLE: Migration-authorized role verified for deletion transaction execution'
        WHEN (r.rolsuper OR (
            has_schema_privilege(target_role.role_name, 'internal', 'USAGE')
            AND has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'SELECT')
            AND has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'INSERT')
            AND has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'DELETE')
        ))
        THEN 'INDEPENDENTLY VERIFIED: Auxiliary role has effective privileges (not explicitly granted by migration)'
        ELSE 'NOT SUITABLE: Lacks required operational privileges'
    END AS execution_suitability
FROM (VALUES 
    ('postgres', 'Migration-Authorized Execution Role (Database Administrator / Superuser)'),
    ('service_role', 'Migration-Authorized Execution Role (Privileged Service / API Client)'),
    ('supabase_admin', 'Auxiliary System Maintenance Role (Evaluated Independently)')
) AS target_role(role_name, role_designation)
LEFT JOIN pg_roles r ON r.rolname = target_role.role_name;

-- 11c. PRIVILEGE PROVENANCE: EXPLICIT DIRECT GRANTS VS INHERITED (PUBLIC OR ROLE MEMBERSHIP)
-- Distinguishes direct explicit grants from privileges inherited through PUBLIC or role membership.
SELECT 
    target_role.role_name,
    'internal.payment_detachment_authorizations' AS relation_name,
    CASE 
        WHEN to_regclass('internal.payment_detachment_authorizations') IS NULL THEN 'TABLE NOT FOUND'
        WHEN r.oid IS NULL THEN 'ROLE NOT FOUND'
        ELSE coalesce((
            SELECT string_agg(a.privilege_type, ', ' ORDER BY a.privilege_type)
            FROM pg_class c
            JOIN pg_namespace n ON n.oid = c.relnamespace
            CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
            WHERE n.nspname = 'internal' AND c.relname = 'payment_detachment_authorizations'
              AND a.grantee = r.oid
        ), 'NONE')
    END AS explicit_direct_grants,
    CASE 
        WHEN to_regclass('internal.payment_detachment_authorizations') IS NULL THEN 'TABLE NOT FOUND'
        WHEN EXISTS (
            SELECT 1 FROM pg_class c
            JOIN pg_namespace n ON n.oid = c.relnamespace
            CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
            WHERE n.nspname = 'internal' AND c.relname = 'payment_detachment_authorizations'
              AND a.grantee = 0
        ) THEN (
            SELECT 'YES: Inherits (' || string_agg(a.privilege_type, ', ' ORDER BY a.privilege_type) || ')'
            FROM pg_class c
            JOIN pg_namespace n ON n.oid = c.relnamespace
            CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
            WHERE n.nspname = 'internal' AND c.relname = 'payment_detachment_authorizations'
              AND a.grantee = 0
        )
        ELSE 'NONE: No PUBLIC grants exist on table'
    END AS inherited_from_public,
    CASE
        WHEN r.oid IS NULL THEN 'N/A'
        WHEN r.rolsuper THEN 'SUPERUSER (Bypasses table ACL checks)'
        WHEN EXISTS (
            SELECT 1 FROM pg_auth_members m
            JOIN pg_roles m_role ON m_role.oid = m.roleid
            WHERE m.member = r.oid
        ) THEN (
            SELECT 'MEMBER OF: ' || string_agg(m_role.rolname, ', ' ORDER BY m_role.rolname)
            FROM pg_auth_members m
            JOIN pg_roles m_role ON m_role.oid = m.roleid
            WHERE m.member = r.oid
        )
        ELSE 'DIRECT ROLE ONLY (No role membership inheritance)'
    END AS membership_inheritance,
    CASE 
        WHEN to_regclass('internal.payment_detachment_authorizations') IS NULL THEN 'TABLE NOT FOUND'
        WHEN r.oid IS NULL THEN 'ROLE NOT FOUND'
        WHEN r.rolsuper THEN 'ALL (Superuser)'
        ELSE concat_ws(', ',
            CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'SELECT') THEN 'SELECT' END,
            CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'INSERT') THEN 'INSERT' END,
            CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'UPDATE') THEN 'UPDATE' END,
            CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'DELETE') THEN 'DELETE' END
        )
    END AS effective_privileges
FROM (VALUES ('postgres'), ('service_role'), ('anon'), ('authenticated')) AS target_role(role_name)
LEFT JOIN pg_roles r ON r.rolname = target_role.role_name;

-- 11d. PUBLIC ACL INSPECTION VIA aclexplode (GRANTEE OID 0)
-- Inspects PUBLIC grants using aclexplode(COALESCE(relacl, acldefault('r', relowner))),
-- identifying PUBLIC by grantee OID = 0.
-- IMPORTANT: In PostgreSQL, PUBLIC is a special pseudo-role and must NEVER be passed
-- as a grantee role name to has_table_privilege.
SELECT 
    'PUBLIC (grantee OID 0)' AS pseudo_role,
    'internal.payment_detachment_authorizations' AS relation_name,
    CASE 
        WHEN to_regclass('internal.payment_detachment_authorizations') IS NULL THEN 
            'TABLE NOT FOUND: internal.payment_detachment_authorizations not deployed (Pending migration)'
        WHEN EXISTS (
            SELECT 1 
            FROM pg_class c
            JOIN pg_namespace n ON n.oid = c.relnamespace
            CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
            WHERE n.nspname = 'internal'
              AND c.relname = 'payment_detachment_authorizations'
              AND a.grantee = 0
        ) THEN 
            'WARNING: EXPLICIT PUBLIC PRIVILEGES DETECTED (' || (
                SELECT string_agg(a.privilege_type, ', ' ORDER BY a.privilege_type)
                FROM pg_class c
                JOIN pg_namespace n ON n.oid = c.relnamespace
                CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
                WHERE n.nspname = 'internal'
                  AND c.relname = 'payment_detachment_authorizations'
                  AND a.grantee = 0
            ) || ')'
        ELSE 'SECURE: Zero explicit privileges granted to PUBLIC (aclexplode grantee 0 is empty)'
    END AS public_acl_status;

-- Explicit ACL records for PUBLIC (if any exist)
SELECT 
    'PUBLIC' AS grantee_name,
    a.grantee AS grantee_oid,
    a.privilege_type,
    a.is_grantable,
    r_grantor.rolname AS grantor
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
LEFT JOIN pg_roles r_grantor ON r_grantor.oid = a.grantor
WHERE n.nspname = 'internal'
  AND c.relname = 'payment_detachment_authorizations'
  AND a.grantee = 0;

-- 11e. EFFECTIVE PRIVILEGE AUDIT FOR UNTRUSTED ROLES (anon, authenticated)
-- Evaluates effective privileges using has_table_privilege() for the actual database
-- roles anon and authenticated, with safe role-existence guards.
SELECT 
    target_role.role_name AS untrusted_role,
    'internal.payment_detachment_authorizations' AS target_relation,
    CASE 
        WHEN to_regclass('internal.payment_detachment_authorizations') IS NULL THEN 
            'TABLE NOT FOUND (Pending migration)'
        WHEN NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = target_role.role_name) THEN 
            'ROLE NOT CONFIGURED IN CLUSTER'
        WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'SELECT') 
          OR has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'INSERT')
          OR has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'UPDATE')
          OR has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'DELETE')
        THEN 'WARNING: UNEXPECTED PRIVILEGES DETECTED (' || 
             concat_ws(', ',
               CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'SELECT') THEN 'SELECT' END,
               CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'INSERT') THEN 'INSERT' END,
               CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'UPDATE') THEN 'UPDATE' END,
               CASE WHEN has_table_privilege(target_role.role_name, 'internal.payment_detachment_authorizations', 'DELETE') THEN 'DELETE' END
             ) || ')'
        ELSE 'SECURE: Zero privileges granted (Locked down against ' || target_role.role_name || ')'
    END AS effective_privilege_status
FROM (VALUES ('anon'), ('authenticated')) AS target_role(role_name);

-- 11f. INFORMATION SCHEMA CATALOG GRANTS (anon, authenticated)
SELECT 
    coalesce(grantee, 'NONE') AS grantee,
    table_schema,
    table_name,
    privilege_type,
    is_grantable
FROM information_schema.table_privileges
WHERE table_schema = 'internal'
  AND table_name = 'payment_detachment_authorizations'
  AND grantee IN ('PUBLIC', 'anon', 'authenticated')
ORDER BY grantee, privilege_type;
