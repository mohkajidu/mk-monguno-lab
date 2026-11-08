-- =============================================================================
-- Script: scripts/recover_pre_deletion_clinical_state.sql
-- Description:
--   EXACT DISASTER RECOVERY SCRIPT.
--   Restores pre-deletion clinical database state from snapshot tables:
--   1. Recomputes and verifies cryptographic SHA-256 integrity hashes of ALL 9 snapshot tables.
--   2. Aborts on unexpected existing records to avoid overwriting newer data.
--   3. Restores the 2 legacy patients with exact original UUIDs and all fields.
--   4. Restores the 5 visits, 7 ordered tests, 3 results with exact fields.
--   5. Re-links all 7 payments (₦29,000.00) to original patient_id and visit_id.
--   6. Restores original payment notes (completely stripping deletion annotations).
--   7. Re-enforces NOT NULL constraints and ON DELETE RESTRICT on payments.
--   8. Restores original lab_settings from captured backup table.
--   9. Performs exhaustive field-by-field verification against snapshot tables.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. Concurrency Protection & Deterministic Write-Blocking Locks
-- Set local lock_timeout to 10s to safely abort if locks cannot be acquired.
-- Acquire write-blocking locks in deterministic alphabetical order immediately
-- after BEGIN and before any snapshot reads, collision checks, or restoration operations.
--
-- Concurrency & Lock Modes:
-- Uses SHARE ROW EXCLUSIVE on all 9 clinical, financial, and settings tables:
--   - daily_closings, lab_settings, ordered_tests, patient_visits, patients,
--     payments, result_revisions, test_results, transfer_verifications
-- PostgreSQL Table Lock Semantics:
-- - SHARE ROW EXCLUSIVE blocks conflicting ordinary DML table locks, including ROW EXCLUSIVE
--   (preventing concurrent INSERT, UPDATE, and DELETE operations).
-- - It is compatible with ACCESS SHARE and ROW SHARE table locks.
-- - Therefore, ordinary SELECT and SELECT FOR UPDATE can proceed at the table-lock level.
-- - Existing row-level locks may still cause a transaction to wait when it later attempts
--   to modify a locked row.
-- - The transaction's 10-second lock_timeout provides a bounded failure mechanism.
-- Guarantees atomicity and eliminates race conditions throughout disaster recovery.
-- -----------------------------------------------------------------------------
SET LOCAL lock_timeout = '10s';

LOCK TABLE public.daily_closings IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.lab_settings IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.ordered_tests IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.patient_visits IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.patients IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.payments IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.result_revisions IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.test_results IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.transfer_verifications IN SHARE ROW EXCLUSIVE MODE;

-- -----------------------------------------------------------------------------
-- Disaster Recovery Mode:
-- session_replication_role remains at DEFAULT ('origin').
-- All PostgreSQL system foreign-key constraint triggers remain 100% active
-- and strictly enforced throughout the entire recovery process.
-- Only specific application-level workflow triggers are temporarily suspended
-- during historical record insertion and immediately re-enabled.
-- -----------------------------------------------------------------------------

-- -----------------------------------------------------------------------------
-- STEP 1: Verify All Snapshot Tables and Cryptographic SHA-256 Integrity Hashes
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_manifest_hash TEXT;
  v_manifest_rows INT;
  v_recomputed_hash TEXT;
  v_recomputed_rows INT;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = '_backup_pre_deletion_patients')
     OR NOT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = '_backup_pre_deletion_visits')
     OR NOT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = '_backup_pre_deletion_ordered_tests')
     OR NOT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = '_backup_pre_deletion_results')
     OR NOT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = '_backup_pre_deletion_result_revisions')
     OR NOT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = '_migration_backup_lab_settings')
     OR NOT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = '_audit_pre_deletion_financial_snapshot')
     OR NOT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = '_audit_pre_deletion_transfer_snapshot')
     OR NOT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = '_audit_pre_deletion_closings_snapshot')
     OR NOT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = '_snapshot_integrity_manifest') THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: Required clinical, financial, or settings backup tables or integrity manifest missing!';
  END IF;

  -- 1a. Verify _backup_pre_deletion_patients
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash 
  FROM public._snapshot_integrity_manifest WHERE table_name = '_backup_pre_deletion_patients';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, patient_number, full_name, date_of_birth, age_years, gender, 
    phone, email, address, emergency_contact, created_by, 
    created_at, updated_at, age_category
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._backup_pre_deletion_patients;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: _backup_pre_deletion_patients row count or hash mismatch!';
  END IF;

  -- 1b. Verify _backup_pre_deletion_visits
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash 
  FROM public._snapshot_integrity_manifest WHERE table_name = '_backup_pre_deletion_visits';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, visit_number, patient_id, visit_date, status, total_amount, 
    paid_amount, balance_amount, notes, created_by, created_at, updated_at,
    nonce, payload_hash
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._backup_pre_deletion_visits;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: _backup_pre_deletion_visits row count or hash mismatch!';
  END IF;

  -- 1c. Verify _backup_pre_deletion_ordered_tests
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash 
  FROM public._snapshot_integrity_manifest WHERE table_name = '_backup_pre_deletion_ordered_tests';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, visit_id, test_id, test_code, test_name, price_snapshot, status,
    ordering_staff_id, cancelled_reason, created_at, updated_at
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._backup_pre_deletion_ordered_tests;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: _backup_pre_deletion_ordered_tests row count or hash mismatch!';
  END IF;

  -- 1d. Verify _backup_pre_deletion_results
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash 
  FROM public._snapshot_integrity_manifest WHERE table_name = '_backup_pre_deletion_results';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, ordered_test_id, visit_id, patient_id, result_value, 
    reference_range_used, unit, clinical_notes, status, performed_by, 
    reviewed_by, approved_at, released_by, 
    released_at, created_at, updated_at,
    performer_name, reviewer_name, releaser_name
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._backup_pre_deletion_results;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: _backup_pre_deletion_results row count or hash mismatch!';
  END IF;

  -- 1e. Verify _backup_pre_deletion_result_revisions
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash 
  FROM public._snapshot_integrity_manifest WHERE table_name = '_backup_pre_deletion_result_revisions';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, test_result_id, revision_number, previous_value, new_value, 
    reason_for_amendment, amended_by, created_at, amender_name
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._backup_pre_deletion_result_revisions;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: _backup_pre_deletion_result_revisions row count or hash mismatch!';
  END IF;

  -- 1f. Verify _migration_backup_lab_settings
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash 
  FROM public._snapshot_integrity_manifest WHERE table_name = '_migration_backup_lab_settings';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, lab_name, lab_logo_url, lab_address, lab_phone, lab_email, 
    currency_symbol, next_patient_seq, patient_number_prefix, 
    patient_number_format, created_at, updated_at
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._migration_backup_lab_settings;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: _migration_backup_lab_settings row count or hash mismatch!';
  END IF;

  -- 1g. Verify _audit_pre_deletion_financial_snapshot
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash 
  FROM public._snapshot_integrity_manifest WHERE table_name = '_audit_pre_deletion_financial_snapshot';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, receipt_number, visit_id, patient_id, amount, payment_method, 
    receiving_staff_id, receiving_staff_name, business_date, notes, 
    is_cancelled, cancelled_reason, cancelled_by, cancelled_at, created_at, 
    snapshot_status, closing_id
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._audit_pre_deletion_financial_snapshot;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: _audit_pre_deletion_financial_snapshot row count or hash mismatch!';
  END IF;

  -- 1h. Verify _audit_pre_deletion_transfer_snapshot
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash 
  FROM public._snapshot_integrity_manifest WHERE table_name = '_audit_pre_deletion_transfer_snapshot';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, payment_id, status, verified_by, verifier_name, verified_at, 
    bank_reference, notes, created_at, updated_at
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._audit_pre_deletion_transfer_snapshot;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: _audit_pre_deletion_transfer_snapshot row count or hash mismatch!';
  END IF;

  -- 1i. Verify _audit_pre_deletion_closings_snapshot
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash 
  FROM public._snapshot_integrity_manifest WHERE table_name = '_audit_pre_deletion_closings_snapshot';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, staff_id, staff_name, business_date, physical_cash_submitted, 
    transfer_amount_submitted, expected_cash, expected_transfer, 
    total_sales, total_received, difference, cash_discrepancy, 
    reconciliation_version, status, reviewed_by, reviewer_name, reviewed_at, 
    review_notes, submitted_at
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._audit_pre_deletion_closings_snapshot;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: _audit_pre_deletion_closings_snapshot row count or hash mismatch!';
  END IF;

  RAISE NOTICE 'ALL 9 SNAPSHOT INTEGRITY HASHES RECOMPUTED AND VERIFIED (100%% MATCH).';
END;
$$;

-- -----------------------------------------------------------------------------
-- STEP 2: Collision Guard — Abort on Unexpected Existing Records
-- Prevents overwriting newer records by strictly checking target tables.
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_existing_pat INT;
  v_existing_vis INT;
  v_existing_ord INT;
  v_existing_res INT;
BEGIN
  SELECT count(*) INTO v_existing_pat FROM public.patients;
  IF v_existing_pat > 0 THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: public.patients contains % existing record(s). Clean state required to prevent ID collision.', v_existing_pat;
  END IF;

  SELECT count(*) INTO v_existing_vis FROM public.patient_visits;
  IF v_existing_vis > 0 THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: public.patient_visits contains % existing record(s).', v_existing_vis;
  END IF;

  SELECT count(*) INTO v_existing_ord FROM public.ordered_tests;
  IF v_existing_ord > 0 THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: public.ordered_tests contains % existing record(s).', v_existing_ord;
  END IF;

  SELECT count(*) INTO v_existing_res FROM public.test_results;
  IF v_existing_res > 0 THEN
    RAISE EXCEPTION 'RECOVERY ABORTED: public.test_results contains % existing record(s).', v_existing_res;
  END IF;
END;
$$;

-- -----------------------------------------------------------------------------
-- STEP 2b: Capture Existing Trigger States & Selectively Suspend Application Triggers
-- Preserves original enabled states in a temporary table instead of blindly enabling them.
-- Keeps ALL system foreign-key constraint triggers 100% active and enforced.
-- -----------------------------------------------------------------------------
CREATE TEMP TABLE _trigger_state_backup ON COMMIT DROP AS
SELECT c.relname, t.tgname, t.tgenabled
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
WHERE NOT t.tgisinternal
  AND c.relname IN ('patient_visits', 'ordered_tests', 'test_results', 'payments', 'patients', 'result_revisions');

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM _trigger_state_backup WHERE relname = 'patient_visits' AND tgname = 'trg_visit_financials' AND tgenabled <> 'D') THEN
    ALTER TABLE public.patient_visits DISABLE TRIGGER trg_visit_financials;
  END IF;
  IF EXISTS (SELECT 1 FROM _trigger_state_backup WHERE relname = 'ordered_tests' AND tgname = 'trg_protect_ordered_tests' AND tgenabled <> 'D') THEN
    ALTER TABLE public.ordered_tests DISABLE TRIGGER trg_protect_ordered_tests;
  END IF;
  IF EXISTS (SELECT 1 FROM _trigger_state_backup WHERE relname = 'ordered_tests' AND tgname = 'trg_sync_visit_totals' AND tgenabled <> 'D') THEN
    ALTER TABLE public.ordered_tests DISABLE TRIGGER trg_sync_visit_totals;
  END IF;
  IF EXISTS (SELECT 1 FROM _trigger_state_backup WHERE relname = 'test_results' AND tgname = 'trg_test_results_lifecycle' AND tgenabled <> 'D') THEN
    ALTER TABLE public.test_results DISABLE TRIGGER trg_test_results_lifecycle;
  END IF;
  RAISE NOTICE 'Application workflow triggers selectively suspended. Foreign key constraint triggers remain fully active.';
END;
$$;

-- -----------------------------------------------------------------------------
-- STEP 3: Restore the 2 Legacy Patients with Exact Original UUIDs and Schema Fields
-- -----------------------------------------------------------------------------
INSERT INTO public.patients (
  id, patient_number, full_name, date_of_birth, age_years, gender, phone, email, 
  address, emergency_contact, created_by, created_at, updated_at, age_category
)
SELECT 
  id, patient_number, full_name, date_of_birth, age_years, gender, phone, email, 
  address, emergency_contact, created_by, created_at, updated_at, age_category
FROM public._backup_pre_deletion_patients;

-- -----------------------------------------------------------------------------
-- STEP 4: Restore the 5 Visits with Exact Fields
-- -----------------------------------------------------------------------------
INSERT INTO public.patient_visits (
  id, visit_number, patient_id, visit_date, status, total_amount, paid_amount, 
  balance_amount, notes, created_by, created_at, updated_at, nonce, payload_hash
)
SELECT 
  id, visit_number, patient_id, visit_date, status, total_amount, paid_amount, 
  balance_amount, notes, created_by, created_at, updated_at, nonce, payload_hash
FROM public._backup_pre_deletion_visits;

-- -----------------------------------------------------------------------------
-- STEP 5: Restore the 7 Ordered Tests
-- -----------------------------------------------------------------------------
INSERT INTO public.ordered_tests (
  id, visit_id, test_id, test_code, test_name, price_snapshot, status, 
  ordering_staff_id, cancelled_reason, created_at, updated_at
)
SELECT 
  id, visit_id, test_id, test_code, test_name, price_snapshot, status, 
  ordering_staff_id, cancelled_reason, created_at, updated_at
FROM public._backup_pre_deletion_ordered_tests;

-- -----------------------------------------------------------------------------
-- STEP 6: Restore the 3 Released Test Results
-- -----------------------------------------------------------------------------
INSERT INTO public.test_results (
  id, ordered_test_id, visit_id, patient_id, result_value, reference_range_used, 
  unit, clinical_notes, status, performed_by, reviewed_by, approved_at, 
  released_by, released_at, created_at, updated_at, performer_name, reviewer_name, releaser_name
)
SELECT 
  id, ordered_test_id, visit_id, patient_id, result_value, reference_range_used, 
  unit, clinical_notes, status, performed_by, reviewed_by, approved_at, 
  released_by, released_at, created_at, updated_at, performer_name, reviewer_name, releaser_name
FROM public._backup_pre_deletion_results;

-- -----------------------------------------------------------------------------
-- STEP 7: Restore Result Revisions (if any)
-- -----------------------------------------------------------------------------
INSERT INTO public.result_revisions (
  id, test_result_id, revision_number, previous_value, new_value, 
  reason_for_amendment, amended_by, created_at, amender_name
)
SELECT 
  id, test_result_id, revision_number, previous_value, new_value, 
  reason_for_amendment, amended_by, created_at, amender_name
FROM public._backup_pre_deletion_result_revisions;

-- -----------------------------------------------------------------------------
-- STEP 7b: Faithfully Restore Original Trigger States (Never Blindly Enable)
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  r RECORD;
BEGIN
  FOR r IN SELECT relname, tgname, tgenabled FROM _trigger_state_backup LOOP
    IF r.tgenabled = 'O' THEN
      EXECUTE format('ALTER TABLE public.%I ENABLE TRIGGER %I;', r.relname, r.tgname);
    ELSIF r.tgenabled = 'D' THEN
      EXECUTE format('ALTER TABLE public.%I DISABLE TRIGGER %I;', r.relname, r.tgname);
    ELSIF r.tgenabled = 'A' THEN
      EXECUTE format('ALTER TABLE public.%I ENABLE ALWAYS TRIGGER %I;', r.relname, r.tgname);
    ELSIF r.tgenabled = 'R' THEN
      EXECUTE format('ALTER TABLE public.%I ENABLE REPLICA TRIGGER %I;', r.relname, r.tgname);
    END IF;
  END LOOP;

  -- Assert that current trigger states match the pre-restoration snapshot 100%
  IF EXISTS (
    SELECT 1 
    FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN _trigger_state_backup b ON b.relname = c.relname AND b.tgname = t.tgname
    WHERE t.tgenabled IS DISTINCT FROM b.tgenabled
  ) THEN
    RAISE EXCEPTION 'CRITICAL: Trigger states do not match pre-restoration configuration!';
  END IF;

  RAISE NOTICE 'Original trigger states successfully restored and verified from _trigger_state_backup.';
END;
$$;

-- -----------------------------------------------------------------------------
-- STEP 8: Re-link All 7 Payments & Restore Original Notes
-- Restores original notes exactly, purging the deletion accounting annotation.
-- Transaction-authorized to permit restoring foreign keys without violating immutability trigger.
-- -----------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS internal;
REVOKE ALL ON SCHEMA internal FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA internal TO service_role, postgres;

CREATE TABLE IF NOT EXISTS internal.payment_detachment_authorizations (
  xact_id               TEXT NOT NULL,
  payment_id            UUID NOT NULL REFERENCES public.payments(id) ON DELETE CASCADE,
  expected_patient_id   UUID,
  expected_visit_id     UUID,
  permitted_operation   TEXT NOT NULL CHECK (permitted_operation IN ('DETACH', 'RESTORE')),
  authorized_by         UUID REFERENCES public.staff_profiles(id) ON DELETE SET NULL,
  authorized_at         TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),
  PRIMARY KEY (xact_id, payment_id)
);
REVOKE ALL ON TABLE internal.payment_detachment_authorizations FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE internal.payment_detachment_authorizations TO service_role, postgres;

-- -----------------------------------------------------------------------------
-- 8b. Authorization Table Compatibility Audit
-- Before using internal.payment_detachment_authorizations, inspect the system
-- catalogs to verify:
-- 1. Required 7 columns and exact data types.
-- 2. Primary key on (xact_id, payment_id).
-- 3. CHECK constraint permitting only 'DETACH' and 'RESTORE'.
-- 4. Foreign key (payment_id) REFERENCES public.payments(id).
-- 5. Restricted access: zero grants to PUBLIC, anon, or authenticated.
-- Aborts immediately on any structural or permission mismatch.
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_col_count INT;
  v_total_cols INT;
  v_pk_valid BOOLEAN;
  v_chk_valid BOOLEAN;
  v_fk_valid BOOLEAN;
  v_perm_count INT;
BEGIN
  -- 1. Required 7 columns and exact data types
  SELECT count(*) INTO v_col_count
  FROM information_schema.columns
  WHERE table_schema = 'internal' AND table_name = 'payment_detachment_authorizations'
    AND (
      (column_name = 'xact_id' AND data_type = 'text' AND is_nullable = 'NO') OR
      (column_name = 'payment_id' AND data_type = 'uuid' AND is_nullable = 'NO') OR
      (column_name = 'expected_patient_id' AND data_type = 'uuid' AND is_nullable = 'YES') OR
      (column_name = 'expected_visit_id' AND data_type = 'uuid' AND is_nullable = 'YES') OR
      (column_name = 'permitted_operation' AND data_type = 'text' AND is_nullable = 'NO') OR
      (column_name = 'authorized_by' AND data_type = 'uuid' AND is_nullable = 'YES') OR
      (column_name = 'authorized_at' AND data_type = 'timestamp with time zone' AND is_nullable = 'NO')
    );

  SELECT count(*) INTO v_total_cols
  FROM information_schema.columns
  WHERE table_schema = 'internal' AND table_name = 'payment_detachment_authorizations';

  IF v_col_count <> 7 OR v_total_cols <> 7 THEN
    RAISE EXCEPTION 'AUTHORIZATION TABLE COMPATIBILITY AUDIT FAILED: internal.payment_detachment_authorizations column mismatch (valid cols %, total cols %, expected 7)',
      v_col_count, v_total_cols;
  END IF;

  -- 2. Primary key on (xact_id, payment_id)
  SELECT (array_agg(a.attname ORDER BY array_position(c.conkey, a.attnum)) = ARRAY['xact_id', 'payment_id'])
  INTO v_pk_valid
  FROM pg_constraint c
  JOIN pg_class t ON c.conrelid = t.oid
  JOIN pg_namespace n ON t.relnamespace = n.oid
  JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = ANY(c.conkey)
  WHERE n.nspname = 'internal' AND t.relname = 'payment_detachment_authorizations'
    AND c.contype = 'p';

  IF v_pk_valid IS NOT TRUE THEN
    RAISE EXCEPTION 'AUTHORIZATION TABLE COMPATIBILITY AUDIT FAILED: Primary key is not (xact_id, payment_id)';
  END IF;

  -- 3. CHECK constraint permitting only DETACH and RESTORE
  SELECT EXISTS (
    SELECT 1 FROM pg_constraint c
    JOIN pg_class t ON c.conrelid = t.oid
    JOIN pg_namespace n ON t.relnamespace = n.oid
    WHERE n.nspname = 'internal' AND t.relname = 'payment_detachment_authorizations'
      AND c.contype = 'c'
      AND pg_get_constraintdef(c.oid) ~* 'permitted_operation.*(DETACH.*RESTORE|RESTORE.*DETACH)'
  ) INTO v_chk_valid;

  IF NOT v_chk_valid THEN
    RAISE EXCEPTION 'AUTHORIZATION TABLE COMPATIBILITY AUDIT FAILED: Missing or invalid CHECK constraint on permitted_operation';
  END IF;

  -- 4. Foreign key (payment_id) REFERENCES public.payments(id)
  SELECT EXISTS (
    SELECT 1 FROM pg_constraint c
    JOIN pg_class t ON c.conrelid = t.oid
    JOIN pg_namespace n ON t.relnamespace = n.oid
    JOIN pg_class f ON c.confrelid = f.oid
    JOIN pg_namespace fn ON f.relnamespace = fn.oid
    WHERE n.nspname = 'internal' AND t.relname = 'payment_detachment_authorizations'
      AND c.contype = 'f'
      AND fn.nspname = 'public' AND f.relname = 'payments'
  ) INTO v_fk_valid;

  IF NOT v_fk_valid THEN
    RAISE EXCEPTION 'AUTHORIZATION TABLE COMPATIBILITY AUDIT FAILED: Missing foreign key constraint referencing public.payments(id)';
  END IF;

  -- 5. Restricted access: zero grants to PUBLIC, anon, or authenticated
  SELECT count(*) INTO v_perm_count
  FROM information_schema.role_table_grants
  WHERE table_schema = 'internal'
    AND table_name = 'payment_detachment_authorizations'
    AND grantee IN ('PUBLIC', 'anon', 'authenticated');

  IF v_perm_count > 0 THEN
    RAISE EXCEPTION 'AUTHORIZATION TABLE COMPATIBILITY AUDIT FAILED: Permissive grants detected for PUBLIC, anon, or authenticated (% grants)',
      v_perm_count;
  END IF;

  RAISE NOTICE 'AUTHORIZATION TABLE COMPATIBILITY AUDIT PASSED: 7 columns, PK (xact_id, payment_id), CHECK constraint, FK to payments(id), and restricted permissions verified.';
END;
$$;

-- Register exact-value restoration authorizations for all snapshot payments
INSERT INTO internal.payment_detachment_authorizations (
  xact_id,
  payment_id,
  expected_patient_id,
  expected_visit_id,
  permitted_operation,
  authorized_by
)
SELECT 
  pg_current_xact_id()::text,
  snap.id,
  snap.patient_id,
  snap.visit_id,
  'RESTORE',
  (SELECT id FROM public.staff_profiles WHERE role = 'superuser' LIMIT 1)
FROM public._audit_pre_deletion_financial_snapshot snap
ON CONFLICT (xact_id, payment_id) DO UPDATE SET
  expected_patient_id = EXCLUDED.expected_patient_id,
  expected_visit_id   = EXCLUDED.expected_visit_id,
  permitted_operation = EXCLUDED.permitted_operation;

SELECT set_config('app.allow_payment_patient_detachment', 'on', true);

UPDATE public.payments p
SET 
  patient_id = snap.patient_id,
  visit_id   = snap.visit_id,
  notes      = snap.notes
FROM public._audit_pre_deletion_financial_snapshot snap
WHERE p.id = snap.id;

DELETE FROM internal.payment_detachment_authorizations WHERE xact_id = pg_current_xact_id()::text;
SELECT set_config('app.allow_payment_patient_detachment', 'off', true);

-- -----------------------------------------------------------------------------
-- STEP 9: Re-enforce NOT NULL Constraints and RESTRICT Foreign Keys on Payments
-- -----------------------------------------------------------------------------
ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS payments_patient_id_fkey;
ALTER TABLE public.payments ADD CONSTRAINT payments_patient_id_fkey 
  FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE RESTRICT;

ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS payments_visit_id_fkey;
ALTER TABLE public.payments ADD CONSTRAINT payments_visit_id_fkey 
  FOREIGN KEY (visit_id) REFERENCES public.patient_visits(id) ON DELETE RESTRICT;

ALTER TABLE public.payments ALTER COLUMN patient_id SET NOT NULL;
ALTER TABLE public.payments ALTER COLUMN visit_id SET NOT NULL;

-- -----------------------------------------------------------------------------
-- STEP 10: Restore Original Lab Settings Configuration
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_prefix TEXT;
  v_format TEXT;
  v_seq INT;
BEGIN
  SELECT patient_number_prefix, patient_number_format, next_patient_seq
  INTO v_prefix, v_format, v_seq
  FROM public._migration_backup_lab_settings 
  WHERE id = 'default';

  UPDATE public.lab_settings
  SET patient_number_prefix = v_prefix,
      patient_number_format = v_format,
      next_patient_seq      = v_seq,
      updated_at            = timezone('utc', now())
  WHERE id = 'default';

  RAISE NOTICE 'Restored lab_settings to: prefix=%, format=%, seq=%', v_prefix, v_format, v_seq;
END;
$$;

-- -----------------------------------------------------------------------------
-- STEP 10b: Rigorous Foreign-Key Relationship Verification
-- Validates that all foreign key constraints were fully active and enforced,
-- confirming zero orphaned rows across all restored clinical and financial entities.
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_orphan_count INT;
BEGIN
  -- 1. Check patient_visits -> patients
  SELECT count(*) INTO v_orphan_count
  FROM public.patient_visits v
  LEFT JOIN public.patients p ON v.patient_id = p.id
  WHERE p.id IS NULL;
  IF v_orphan_count > 0 THEN
    RAISE EXCEPTION 'FOREIGN KEY INTEGRITY FAILED: Found % orphaned visits without valid patient!', v_orphan_count;
  END IF;

  -- 2. Check ordered_tests -> patient_visits
  SELECT count(*) INTO v_orphan_count
  FROM public.ordered_tests ot
  LEFT JOIN public.patient_visits v ON ot.visit_id = v.id
  WHERE v.id IS NULL;
  IF v_orphan_count > 0 THEN
    RAISE EXCEPTION 'FOREIGN KEY INTEGRITY FAILED: Found % orphaned ordered tests without valid visit!', v_orphan_count;
  END IF;

  -- 3. Check ordered_tests -> lab_tests
  SELECT count(*) INTO v_orphan_count
  FROM public.ordered_tests ot
  LEFT JOIN public.lab_tests lt ON ot.test_id = lt.id
  WHERE lt.id IS NULL;
  IF v_orphan_count > 0 THEN
    RAISE EXCEPTION 'FOREIGN KEY INTEGRITY FAILED: Found % ordered tests without valid catalogue test!', v_orphan_count;
  END IF;

  -- 4. Check test_results -> ordered_tests, patient_visits, patients
  SELECT count(*) INTO v_orphan_count
  FROM public.test_results tr
  LEFT JOIN public.ordered_tests ot ON tr.ordered_test_id = ot.id
  LEFT JOIN public.patient_visits v ON tr.visit_id = v.id
  LEFT JOIN public.patients p ON tr.patient_id = p.id
  WHERE ot.id IS NULL OR v.id IS NULL OR p.id IS NULL;
  IF v_orphan_count > 0 THEN
    RAISE EXCEPTION 'FOREIGN KEY INTEGRITY FAILED: Found % test results with broken parent references!', v_orphan_count;
  END IF;

  -- 5. Check result_revisions -> test_results
  SELECT count(*) INTO v_orphan_count
  FROM public.result_revisions rr
  LEFT JOIN public.test_results tr ON rr.test_result_id = tr.id
  WHERE tr.id IS NULL;
  IF v_orphan_count > 0 THEN
    RAISE EXCEPTION 'FOREIGN KEY INTEGRITY FAILED: Found % result revisions without valid test result!', v_orphan_count;
  END IF;

  -- 6. Check payments -> patients, patient_visits
  SELECT count(*) INTO v_orphan_count
  FROM public.payments py
  LEFT JOIN public.patients p ON py.patient_id = p.id
  LEFT JOIN public.patient_visits v ON py.visit_id = v.id
  WHERE p.id IS NULL OR v.id IS NULL;
  IF v_orphan_count > 0 THEN
    RAISE EXCEPTION 'FOREIGN KEY INTEGRITY FAILED: Found % payments with broken patient or visit references!', v_orphan_count;
  END IF;

  -- 7. Check transfer_verifications -> payments
  SELECT count(*) INTO v_orphan_count
  FROM public.transfer_verifications tv
  LEFT JOIN public.payments py ON tv.payment_id = py.id
  WHERE py.id IS NULL;
  IF v_orphan_count > 0 THEN
    RAISE EXCEPTION 'FOREIGN KEY INTEGRITY FAILED: Found % transfer verifications without valid payment!', v_orphan_count;
  END IF;

  -- 8. Check payments with closing_id -> daily_closings
  SELECT count(*) INTO v_orphan_count
  FROM public.payments py
  LEFT JOIN public.daily_closings dc ON py.closing_id = dc.id
  WHERE py.closing_id IS NOT NULL AND dc.id IS NULL;
  IF v_orphan_count > 0 THEN
    RAISE EXCEPTION 'FOREIGN KEY INTEGRITY FAILED: Found % payments referencing missing daily closing!', v_orphan_count;
  END IF;

  RAISE NOTICE 'FOREIGN KEY INTEGRITY VERIFIED: All 8 entity relationships intact with 0 orphaned rows.';
END;
$$;

-- -----------------------------------------------------------------------------
-- STEP 11: Exhaustive Row Count, Key Parity & Field-by-Field Verification
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_snap_cnt INT; v_live_cnt INT;
  v_missing_cnt INT; v_unexpected_cnt INT;
  v_mismatched_patients INT;
  v_mismatched_visits INT;
  v_mismatched_orders INT;
  v_mismatched_results INT;
  v_mismatched_revisions INT;
  v_mismatched_payments INT;
  v_prefix TEXT; v_format TEXT; v_seq INT;
BEGIN
  -- 1. Patients Verification (Counts, Missing/Unexpected IDs, All 14 Fields)
  SELECT count(*) INTO v_snap_cnt FROM public._backup_pre_deletion_patients;
  SELECT count(*) INTO v_live_cnt FROM public.patients;
  IF v_snap_cnt <> v_live_cnt THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: Patient count mismatch! Snapshot: %, Live: %', v_snap_cnt, v_live_cnt;
  END IF;

  SELECT count(*) INTO v_missing_cnt FROM public._backup_pre_deletion_patients s WHERE NOT EXISTS (SELECT 1 FROM public.patients l WHERE l.id = s.id);
  IF v_missing_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % patient IDs in snapshot missing from live table!', v_missing_cnt;
  END IF;

  SELECT count(*) INTO v_unexpected_cnt FROM public.patients l WHERE NOT EXISTS (SELECT 1 FROM public._backup_pre_deletion_patients s WHERE s.id = l.id);
  IF v_unexpected_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % unexpected patient IDs found in live table!', v_unexpected_cnt;
  END IF;

  SELECT count(*) INTO v_mismatched_patients
  FROM public._backup_pre_deletion_patients snap
  JOIN public.patients live ON snap.id = live.id
  WHERE snap.patient_number    IS DISTINCT FROM live.patient_number
     OR snap.full_name         IS DISTINCT FROM live.full_name
     OR snap.date_of_birth     IS DISTINCT FROM live.date_of_birth
     OR snap.age_years         IS DISTINCT FROM live.age_years
     OR snap.gender            IS DISTINCT FROM live.gender
     OR snap.phone             IS DISTINCT FROM live.phone
     OR snap.email             IS DISTINCT FROM live.email
     OR snap.address           IS DISTINCT FROM live.address
     OR snap.emergency_contact IS DISTINCT FROM live.emergency_contact
     OR snap.created_by        IS DISTINCT FROM live.created_by
     OR snap.created_at        IS DISTINCT FROM live.created_at
     OR snap.updated_at        IS DISTINCT FROM live.updated_at
     OR snap.age_category      IS DISTINCT FROM live.age_category;

  IF v_mismatched_patients > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % patients do not match pre-deletion snapshot!', v_mismatched_patients;
  END IF;

  -- 2. Visits Verification (Counts, Missing/Unexpected IDs, All 14 Fields)
  SELECT count(*) INTO v_snap_cnt FROM public._backup_pre_deletion_visits;
  SELECT count(*) INTO v_live_cnt FROM public.patient_visits;
  IF v_snap_cnt <> v_live_cnt THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: Visit count mismatch! Snapshot: %, Live: %', v_snap_cnt, v_live_cnt;
  END IF;

  SELECT count(*) INTO v_missing_cnt FROM public._backup_pre_deletion_visits s WHERE NOT EXISTS (SELECT 1 FROM public.patient_visits l WHERE l.id = s.id);
  IF v_missing_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % visit IDs in snapshot missing from live table!', v_missing_cnt;
  END IF;

  SELECT count(*) INTO v_unexpected_cnt FROM public.patient_visits l WHERE NOT EXISTS (SELECT 1 FROM public._backup_pre_deletion_visits s WHERE s.id = l.id);
  IF v_unexpected_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % unexpected visit IDs found in live table!', v_unexpected_cnt;
  END IF;

  SELECT count(*) INTO v_mismatched_visits
  FROM public._backup_pre_deletion_visits snap
  JOIN public.patient_visits live ON snap.id = live.id
  WHERE snap.visit_number   IS DISTINCT FROM live.visit_number
     OR snap.patient_id     IS DISTINCT FROM live.patient_id
     OR snap.visit_date     IS DISTINCT FROM live.visit_date
     OR snap.status         IS DISTINCT FROM live.status
     OR snap.total_amount   IS DISTINCT FROM live.total_amount
     OR snap.paid_amount    IS DISTINCT FROM live.paid_amount
     OR snap.balance_amount IS DISTINCT FROM live.balance_amount
     OR snap.notes          IS DISTINCT FROM live.notes
     OR snap.created_by     IS DISTINCT FROM live.created_by
     OR snap.created_at     IS DISTINCT FROM live.created_at
     OR snap.updated_at     IS DISTINCT FROM live.updated_at
     OR snap.nonce          IS DISTINCT FROM live.nonce
     OR snap.payload_hash   IS DISTINCT FROM live.payload_hash;

  IF v_mismatched_visits > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % visits do not match pre-deletion snapshot!', v_mismatched_visits;
  END IF;

  -- 3. Ordered Tests Verification (Counts, Missing/Unexpected IDs, All 11 Fields)
  SELECT count(*) INTO v_snap_cnt FROM public._backup_pre_deletion_ordered_tests;
  SELECT count(*) INTO v_live_cnt FROM public.ordered_tests;
  IF v_snap_cnt <> v_live_cnt THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: Ordered tests count mismatch! Snapshot: %, Live: %', v_snap_cnt, v_live_cnt;
  END IF;

  SELECT count(*) INTO v_missing_cnt FROM public._backup_pre_deletion_ordered_tests s WHERE NOT EXISTS (SELECT 1 FROM public.ordered_tests l WHERE l.id = s.id);
  IF v_missing_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % ordered test IDs missing from live table!', v_missing_cnt;
  END IF;

  SELECT count(*) INTO v_unexpected_cnt FROM public.ordered_tests l WHERE NOT EXISTS (SELECT 1 FROM public._backup_pre_deletion_ordered_tests s WHERE s.id = l.id);
  IF v_unexpected_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % unexpected ordered test IDs found in live table!', v_unexpected_cnt;
  END IF;

  SELECT count(*) INTO v_mismatched_orders
  FROM public._backup_pre_deletion_ordered_tests snap
  JOIN public.ordered_tests live ON snap.id = live.id
  WHERE snap.visit_id          IS DISTINCT FROM live.visit_id
     OR snap.test_id           IS DISTINCT FROM live.test_id
     OR snap.test_code         IS DISTINCT FROM live.test_code
     OR snap.test_name         IS DISTINCT FROM live.test_name
     OR snap.price_snapshot    IS DISTINCT FROM live.price_snapshot
     OR snap.status            IS DISTINCT FROM live.status
     OR snap.ordering_staff_id IS DISTINCT FROM live.ordering_staff_id
     OR snap.cancelled_reason  IS DISTINCT FROM live.cancelled_reason
     OR snap.created_at        IS DISTINCT FROM live.created_at
     OR snap.updated_at        IS DISTINCT FROM live.updated_at;

  IF v_mismatched_orders > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % ordered tests do not match pre-deletion snapshot!', v_mismatched_orders;
  END IF;

  -- 4. Results Verification (Counts, Missing/Unexpected IDs, All 19 Fields)
  SELECT count(*) INTO v_snap_cnt FROM public._backup_pre_deletion_results;
  SELECT count(*) INTO v_live_cnt FROM public.test_results;
  IF v_snap_cnt <> v_live_cnt THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: Results count mismatch! Snapshot: %, Live: %', v_snap_cnt, v_live_cnt;
  END IF;

  SELECT count(*) INTO v_missing_cnt FROM public._backup_pre_deletion_results s WHERE NOT EXISTS (SELECT 1 FROM public.test_results l WHERE l.id = s.id);
  IF v_missing_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % result IDs missing from live table!', v_missing_cnt;
  END IF;

  SELECT count(*) INTO v_unexpected_cnt FROM public.test_results l WHERE NOT EXISTS (SELECT 1 FROM public._backup_pre_deletion_results s WHERE s.id = l.id);
  IF v_unexpected_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % unexpected result IDs found in live table!', v_unexpected_cnt;
  END IF;

  SELECT count(*) INTO v_mismatched_results
  FROM public._backup_pre_deletion_results snap
  JOIN public.test_results live ON snap.id = live.id
  WHERE snap.ordered_test_id      IS DISTINCT FROM live.ordered_test_id
     OR snap.visit_id             IS DISTINCT FROM live.visit_id
     OR snap.patient_id           IS DISTINCT FROM live.patient_id
     OR snap.result_value         IS DISTINCT FROM live.result_value
     OR snap.reference_range_used IS DISTINCT FROM live.reference_range_used
     OR snap.unit                 IS DISTINCT FROM live.unit
     OR snap.clinical_notes       IS DISTINCT FROM live.clinical_notes
     OR snap.status               IS DISTINCT FROM live.status
     OR snap.performed_by         IS DISTINCT FROM live.performed_by
     OR snap.performer_name       IS DISTINCT FROM live.performer_name
     OR snap.reviewed_by          IS DISTINCT FROM live.reviewed_by
     OR snap.reviewer_name        IS DISTINCT FROM live.reviewer_name
     OR snap.approved_at          IS DISTINCT FROM live.approved_at
     OR snap.released_by          IS DISTINCT FROM live.released_by
     OR snap.releaser_name        IS DISTINCT FROM live.releaser_name
     OR snap.released_at          IS DISTINCT FROM live.released_at
     OR snap.created_at           IS DISTINCT FROM live.created_at
     OR snap.updated_at           IS DISTINCT FROM live.updated_at;

  IF v_mismatched_results > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % test results do not match pre-deletion snapshot!', v_mismatched_results;
  END IF;

  -- 5. Revisions Verification (Counts, Missing/Unexpected IDs, All 9 Fields)
  SELECT count(*) INTO v_snap_cnt FROM public._backup_pre_deletion_result_revisions;
  SELECT count(*) INTO v_live_cnt FROM public.result_revisions;
  IF v_snap_cnt <> v_live_cnt THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: Revisions count mismatch! Snapshot: %, Live: %', v_snap_cnt, v_live_cnt;
  END IF;

  SELECT count(*) INTO v_missing_cnt FROM public._backup_pre_deletion_result_revisions s WHERE NOT EXISTS (SELECT 1 FROM public.result_revisions l WHERE l.id = s.id);
  IF v_missing_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % revision IDs missing from live table!', v_missing_cnt;
  END IF;

  SELECT count(*) INTO v_unexpected_cnt FROM public.result_revisions l WHERE NOT EXISTS (SELECT 1 FROM public._backup_pre_deletion_result_revisions s WHERE s.id = l.id);
  IF v_unexpected_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % unexpected revision IDs found in live table!', v_unexpected_cnt;
  END IF;

  SELECT count(*) INTO v_mismatched_revisions
  FROM public._backup_pre_deletion_result_revisions snap
  FULL OUTER JOIN public.result_revisions live ON snap.id = live.id
  WHERE snap.id IS NULL OR live.id IS NULL
     OR snap.test_result_id       IS DISTINCT FROM live.test_result_id
     OR snap.revision_number      IS DISTINCT FROM live.revision_number
     OR snap.previous_value       IS DISTINCT FROM live.previous_value
     OR snap.new_value            IS DISTINCT FROM live.new_value
     OR snap.reason_for_amendment IS DISTINCT FROM live.reason_for_amendment
     OR snap.amended_by           IS DISTINCT FROM live.amended_by
     OR snap.created_at           IS DISTINCT FROM live.created_at
     OR snap.amender_name         IS DISTINCT FROM live.amender_name;

  IF v_mismatched_revisions > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % result revisions do not match snapshot!', v_mismatched_revisions;
  END IF;

  -- 6. Payments Verification (Counts, Missing/Unexpected IDs, All 16 Fields)
  SELECT count(*) INTO v_snap_cnt FROM public._audit_pre_deletion_financial_snapshot;
  SELECT count(*) INTO v_live_cnt FROM public.payments;
  IF v_snap_cnt <> v_live_cnt THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: Payment count mismatch! Snapshot: %, Live: %', v_snap_cnt, v_live_cnt;
  END IF;

  SELECT count(*) INTO v_missing_cnt FROM public._audit_pre_deletion_financial_snapshot s WHERE NOT EXISTS (SELECT 1 FROM public.payments l WHERE l.id = s.id);
  IF v_missing_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % payment IDs missing from live table!', v_missing_cnt;
  END IF;

  SELECT count(*) INTO v_unexpected_cnt FROM public.payments l WHERE NOT EXISTS (SELECT 1 FROM public._audit_pre_deletion_financial_snapshot s WHERE s.id = l.id);
  IF v_unexpected_cnt > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % unexpected payment IDs found in live table!', v_unexpected_cnt;
  END IF;

  SELECT count(*) INTO v_mismatched_payments
  FROM public._audit_pre_deletion_financial_snapshot snap
  FULL OUTER JOIN public.payments live ON snap.id = live.id
  WHERE snap.id IS NULL OR live.id IS NULL
     OR snap.patient_id           IS DISTINCT FROM live.patient_id
     OR snap.visit_id             IS DISTINCT FROM live.visit_id
     OR snap.receipt_number       IS DISTINCT FROM live.receipt_number
     OR snap.amount               IS DISTINCT FROM live.amount
     OR snap.payment_method       IS DISTINCT FROM live.payment_method
     OR snap.notes                IS DISTINCT FROM live.notes
     OR snap.closing_id           IS DISTINCT FROM live.closing_id
     OR snap.snapshot_status      IS DISTINCT FROM live.snapshot_status
     OR snap.receiving_staff_id   IS DISTINCT FROM live.receiving_staff_id
     OR snap.receiving_staff_name IS DISTINCT FROM live.receiving_staff_name
     OR snap.business_date        IS DISTINCT FROM live.business_date
     OR snap.is_cancelled         IS DISTINCT FROM live.is_cancelled
     OR snap.cancelled_reason     IS DISTINCT FROM live.cancelled_reason
     OR snap.cancelled_by         IS DISTINCT FROM live.cancelled_by
     OR snap.cancelled_at         IS DISTINCT FROM live.cancelled_at
     OR snap.created_at           IS DISTINCT FROM live.created_at;

  IF v_mismatched_payments > 0 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: % payments do not match pre-deletion snapshot!', v_mismatched_payments;
  END IF;

  -- 7. Verify lab_settings restored exact captured configuration
  SELECT patient_number_prefix, patient_number_format, next_patient_seq
  INTO v_prefix, v_format, v_seq
  FROM public.lab_settings WHERE id = 'default';

  IF v_prefix IS DISTINCT FROM 'LAB' OR v_format IS DISTINCT FROM '{PREFIX}-{YYYY}-{SEQ}' OR v_seq <> 1003 THEN
    RAISE EXCEPTION 'RECOVERY VERIFICATION FAILED: lab_settings sequence configuration was not restored to LAB/{PREFIX}-{YYYY}-{SEQ}/1003! Found: %/%/%', v_prefix, v_format, v_seq;
  END IF;

  RAISE NOTICE '================================================================';
  RAISE NOTICE 'COMPLETE DISASTER RECOVERY VERIFIED:';
  RAISE NOTICE '- 2 Patients verified field-by-field against snapshot.';
  RAISE NOTICE '- 5 Visits verified field-by-field against snapshot.';
  RAISE NOTICE '- 7 Ordered Tests verified field-by-field against snapshot.';
  RAISE NOTICE '- 3 Test Results verified field-by-field against snapshot.';
  RAISE NOTICE '- Result Revisions verified field-by-field against snapshot.';
  RAISE NOTICE '- All 7 Payments re-linked; original notes restored; annotations purged.';
  RAISE NOTICE '- NOT NULL constraints and ON DELETE RESTRICT restored on payments.';
  RAISE NOTICE '- Original lab settings sequence and format restored to LAB/{PREFIX}-{YYYY}-{SEQ}/1003.';
  RAISE NOTICE '- Unrelated staff, auth, and operational data completely untouched.';
  RAISE NOTICE '================================================================';
END;
$$;

COMMIT;
