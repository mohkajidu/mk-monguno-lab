-- =============================================================================
-- Script: scripts/execute_deletion_transaction.sql
-- Description:
--   Controlled, transactional permanent deletion of the 2 legacy training patients
--   (Doctor Isa / LAB-2026-1001 and Mohammed Bukar Kajidu / LAB-2026-1002)
--   and their clinical history, while PRESERVING ALL 7 PAYMENTS (₦29,000.00) AND ALL 5 DAILY CLOSINGS.
--
-- STRICT PRESERVATION & PRIVACY RULES:
--   1. All 5 daily closings (including 15413c27-d75c-444a-a2f8-3fde34224ed1 and cca82ba7-a20d-4008-8b96-5f85232ae25f)
--      are NEVER DELETED.
--   2. Historical cash discrepancies (-₦8,500.00, +₦10,000.00, and all closing figures) are UNTOUCHED.
--   3. Payment REC-202611-9119 (₦10,500.00 cash) is NOT UNLINKED from closing 15413c27...
--      Its closing_id remains intact.
--   4. Historical payment notes are STRICTLY PRESERVED without silent rewriting.
--      The authentic accounting notes contain zero patient PII.
--   5. Recomputes and verifies SHA-256 hashes of ALL snapshot tables (clinical,
--      settings, transfers, closings) BEFORE executing any ALTER, UPDATE, or DELETE.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. Concurrency Protection & Deterministic Write-Blocking Locks
-- Set local lock_timeout to 10s to safely abort if locks cannot be acquired.
-- Acquire write-blocking locks in deterministic alphabetical order before any
-- precondition reads. Locks remain held through COMMIT.
--
-- Safety and Concurrency Rationale:
-- - SHARE mode on public.daily_closings and public.transfer_verifications:
--   Permits concurrent read queries (SELECT with ACCESS SHARE) while strictly
--   blocking concurrent INSERT, UPDATE, or DELETE operations. This prevents
--   concurrent cashier closings or transfer audits from modifying financial
--   records during deletion.
-- - EXCLUSIVE mode on public.ordered_tests, public.patient_visits, public.patients,
--   public.payments, public.result_revisions, and public.test_results:
--   - PostgreSQL EXCLUSIVE locks block concurrent writes that require conflicting
--     locks (such as ROW EXCLUSIVE, SHARE, SHARE ROW EXCLUSIVE, or EXCLUSIVE).
--   - Ordinary concurrent read queries (SELECT statements using ACCESS SHARE) can
--     still proceed concurrently, as EXCLUSIVE mode does not block ACCESS SHARE.
--   - DDL operations (such as ALTER TABLE ... DROP/ADD CONSTRAINT) that require
--     stronger locks (ACCESS EXCLUSIVE) may wait for existing queries to finish.
--   - The transaction's 10-second lock_timeout provides a bounded failure mechanism,
--     ensuring that if any conflicting lock cannot be acquired within 10 seconds,
--     the entire deletion transaction aborts safely rather than blocking indefinitely.
-- -----------------------------------------------------------------------------
SET LOCAL lock_timeout = '10s';

LOCK TABLE public.daily_closings IN SHARE MODE;
LOCK TABLE public.ordered_tests IN EXCLUSIVE MODE;
LOCK TABLE public.patient_visits IN EXCLUSIVE MODE;
LOCK TABLE public.patients IN EXCLUSIVE MODE;
LOCK TABLE public.payments IN EXCLUSIVE MODE;
LOCK TABLE public.result_revisions IN EXCLUSIVE MODE;
LOCK TABLE public.test_results IN EXCLUSIVE MODE;
LOCK TABLE public.transfer_verifications IN SHARE MODE;

-- -----------------------------------------------------------------------------
-- STEP 1: Precondition Assertions & Cryptographic Snapshot Hash Verification
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_pat_count INT;
  v_vis_count INT;
  v_ord_count INT;
  v_res_count INT;
  v_pay_count INT;
  v_pay_total NUMERIC(14,2);
  v_pay_cash NUMERIC(14,2);
  v_pay_transfer NUMERIC(14,2);
  v_dc_count  INT;

  -- Hash verification variables
  v_manifest_hash TEXT;
  v_manifest_rows INT;
  v_recomputed_hash TEXT;
  v_recomputed_rows INT;
BEGIN
  -- SAFETY GUARD A: Ensure pre-deletion snapshot tables and manifest exist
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
    RAISE EXCEPTION 'SAFETY GUARD ABORT: Pre-deletion snapshot tables or integrity manifest missing! You must execute capture scripts first.';
  END IF;

  -- SAFETY GUARD 1: Verify _backup_pre_deletion_patients
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash
  FROM public._snapshot_integrity_manifest WHERE table_name = '_backup_pre_deletion_patients';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, patient_number, full_name, date_of_birth, age_years, gender, 
    phone, email, address, emergency_contact, created_by, 
    created_at, updated_at, age_category
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._backup_pre_deletion_patients;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'SNAPSHOT INTEGRITY FAILURE: _backup_pre_deletion_patients row count (% vs %) or hash mismatch before deletion!', v_manifest_rows, v_recomputed_rows;
  END IF;

  -- SAFETY GUARD 2: Verify _backup_pre_deletion_visits
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash
  FROM public._snapshot_integrity_manifest WHERE table_name = '_backup_pre_deletion_visits';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, visit_number, patient_id, visit_date, status, total_amount, 
    paid_amount, balance_amount, notes, created_by, created_at, updated_at,
    nonce, payload_hash
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._backup_pre_deletion_visits;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'SNAPSHOT INTEGRITY FAILURE: _backup_pre_deletion_visits row count (% vs %) or hash mismatch before deletion!', v_manifest_rows, v_recomputed_rows;
  END IF;

  -- SAFETY GUARD 3: Verify _backup_pre_deletion_ordered_tests
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash
  FROM public._snapshot_integrity_manifest WHERE table_name = '_backup_pre_deletion_ordered_tests';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, visit_id, test_id, test_code, test_name, price_snapshot, status,
    ordering_staff_id, cancelled_reason, created_at, updated_at
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._backup_pre_deletion_ordered_tests;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'SNAPSHOT INTEGRITY FAILURE: _backup_pre_deletion_ordered_tests row count (% vs %) or hash mismatch before deletion!', v_manifest_rows, v_recomputed_rows;
  END IF;

  -- SAFETY GUARD 4: Verify _backup_pre_deletion_results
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
    RAISE EXCEPTION 'SNAPSHOT INTEGRITY FAILURE: _backup_pre_deletion_results row count (% vs %) or hash mismatch before deletion!', v_manifest_rows, v_recomputed_rows;
  END IF;

  -- SAFETY GUARD 5: Verify _backup_pre_deletion_result_revisions
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash
  FROM public._snapshot_integrity_manifest WHERE table_name = '_backup_pre_deletion_result_revisions';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, test_result_id, revision_number, previous_value, new_value, 
    reason_for_amendment, amended_by, created_at, amender_name
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._backup_pre_deletion_result_revisions;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'SNAPSHOT INTEGRITY FAILURE: _backup_pre_deletion_result_revisions row count (% vs %) or hash mismatch before deletion!', v_manifest_rows, v_recomputed_rows;
  END IF;

  -- SAFETY GUARD 6: Verify _migration_backup_lab_settings
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash
  FROM public._snapshot_integrity_manifest WHERE table_name = '_migration_backup_lab_settings';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, lab_name, lab_logo_url, lab_address, lab_phone, lab_email, 
    currency_symbol, next_patient_seq, patient_number_prefix, 
    patient_number_format, created_at, updated_at
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._migration_backup_lab_settings;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'SNAPSHOT INTEGRITY FAILURE: _migration_backup_lab_settings row count (% vs %) or hash mismatch before deletion!', v_manifest_rows, v_recomputed_rows;
  END IF;

  -- SAFETY GUARD 7: Verify _audit_pre_deletion_financial_snapshot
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
    RAISE EXCEPTION 'SNAPSHOT INTEGRITY FAILURE: _audit_pre_deletion_financial_snapshot row count (% vs %) or hash mismatch before deletion!', v_manifest_rows, v_recomputed_rows;
  END IF;

  -- SAFETY GUARD 8: Verify _audit_pre_deletion_transfer_snapshot
  SELECT row_count, canonical_hash INTO v_manifest_rows, v_manifest_hash
  FROM public._snapshot_integrity_manifest WHERE table_name = '_audit_pre_deletion_transfer_snapshot';
  SELECT count(*)::int, encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(
    id, payment_id, status, verified_by, verifier_name, verified_at, 
    bank_reference, notes, created_at, updated_at
  ) ORDER BY id)::text, '[]'), 'UTF8')), 'hex') INTO v_recomputed_rows, v_recomputed_hash 
  FROM public._audit_pre_deletion_transfer_snapshot;
  IF v_manifest_rows IS DISTINCT FROM v_recomputed_rows OR v_manifest_hash IS DISTINCT FROM v_recomputed_hash THEN
    RAISE EXCEPTION 'SNAPSHOT INTEGRITY FAILURE: _audit_pre_deletion_transfer_snapshot row count (% vs %) or hash mismatch before deletion!', v_manifest_rows, v_recomputed_rows;
  END IF;

  -- SAFETY GUARD 9: Verify _audit_pre_deletion_closings_snapshot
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
    RAISE EXCEPTION 'SNAPSHOT INTEGRITY FAILURE: _audit_pre_deletion_closings_snapshot row count (% vs %) or hash mismatch before deletion!', v_manifest_rows, v_recomputed_rows;
  END IF;

  -- Assert exactly the 2 approved target legacy patients exist in live database
  SELECT count(*) INTO v_pat_count
  FROM public.patients
  WHERE id IN (SELECT id FROM public._backup_pre_deletion_patients);
  IF v_pat_count <> 2 THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Expected 2 target legacy patients matching snapshot, found %', v_pat_count;
  END IF;

  -- Assert total patients in table is exactly 2
  SELECT count(*) INTO v_pat_count FROM public.patients;
  IF v_pat_count <> 2 THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Total database patients is %, expected exactly 2', v_pat_count;
  END IF;

  -- Assert exactly 6 visits
  SELECT count(*) INTO v_vis_count
  FROM public.patient_visits
  WHERE patient_id IN (SELECT id FROM public._backup_pre_deletion_patients);
  IF v_vis_count <> 6 THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Expected 5 target visits, found %', v_vis_count;
  END IF;

  -- Assert exactly 8 ordered tests
  SELECT count(*) INTO v_ord_count
  FROM public.ordered_tests ot
  JOIN public.patient_visits pv ON ot.visit_id = pv.id
  WHERE pv.patient_id IN (SELECT id FROM public._backup_pre_deletion_patients);
  IF v_ord_count <> 8 THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Expected 7 ordered tests, found %', v_ord_count;
  END IF;

  -- Assert exactly 4 released test results
  SELECT count(*) INTO v_res_count
  FROM public.test_results
  WHERE patient_id IN (SELECT id FROM public._backup_pre_deletion_patients);
  IF v_res_count <> 4 THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Expected 3 test results, found %', v_res_count;
  END IF;

  -- Assert exactly 7 payments totaling ₦29,000.00 (Cash ₦12,750.00, Transfer ₦16,250.00)
  SELECT 
    count(*), 
    coalesce(sum(amount), 0.00),
    coalesce(sum(CASE WHEN payment_method = 'Cash' THEN amount ELSE 0 END), 0.00),
    coalesce(sum(CASE WHEN payment_method = 'Transfer' THEN amount ELSE 0 END), 0.00)
  INTO v_pay_count, v_pay_total, v_pay_cash, v_pay_transfer
  FROM public.payments;

  IF v_pay_count <> 7 OR v_pay_total <> 29000.00 OR v_pay_cash <> 12750.00 OR v_pay_transfer <> 16250.00 THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Expected 7 payments totaling ₦29,000.00 (Cash ₦12,750.00, Transfer ₦16,250.00), found % totaling ₦% (Cash ₦%, Transfer ₦%)', 
      v_pay_count, v_pay_total, v_pay_cash, v_pay_transfer;
  END IF;

  -- Exact per-receipt checks for all 7 payments (amounts, methods, closing links)
  IF NOT EXISTS (
    SELECT 1 FROM public.payments 
    WHERE receipt_number = 'REC-202611-9119' 
      AND amount = 10500.00 
      AND payment_method = 'Cash' 
      AND closing_id = '15413c27-d75c-444a-a2f8-3fde34224ed1'::uuid
  ) THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Payment REC-202611-9119 (₦10,500.00 Cash linked to closing 15413c27) is missing or altered!';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.payments 
    WHERE receipt_number = 'REC-202611-5110A' 
      AND amount = 750.00 
      AND payment_method = 'Cash'
  ) THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Payment REC-202611-5110A (₦750.00 Cash) is missing or altered!';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.payments 
    WHERE receipt_number = 'REC-202611-5110B' 
      AND amount = 750.00 
      AND payment_method = 'Transfer'
  ) THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Payment REC-202611-5110B (₦750.00 Transfer) is missing or altered!';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.payments 
    WHERE receipt_number = 'REC-202611-6085' 
      AND amount = 1500.00 
      AND payment_method = 'Transfer'
  ) THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Payment REC-202611-6085 (₦1,500.00 Transfer) is missing or altered!';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.payments 
    WHERE receipt_number = 'REC-202611-4096' 
      AND amount = 7000.00 
      AND payment_method = 'Transfer'
  ) THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Payment REC-202611-4096 (₦7,000.00 Transfer) is missing or altered!';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.payments 
    WHERE receipt_number = 'REC-202611-9220' 
      AND amount = 7000.00 
      AND payment_method = 'Transfer'
  ) THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Payment REC-202611-9220 (₦7,000.00 Transfer) is missing or altered!';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.payments 
    WHERE receipt_number = 'REC-202611-8194' 
      AND amount = 1500.00 
      AND payment_method = 'Cash'
  ) THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Payment REC-202611-8194 (₦1,500.00 Cash) is missing or altered!';
  END IF;

  -- Exact per-closing checks for daily closings and all reconciliation fields
  IF NOT EXISTS (
    SELECT 1 FROM public.daily_closings
    WHERE id = '15413c27-d75c-444a-a2f8-3fde34224ed1'::uuid
      AND business_date = '2026-11-02'
      AND physical_cash_submitted = 2000.00
      AND expected_cash = 10500.00
      AND cash_discrepancy = -8500.00
      AND status = 'submitted'
      AND total_sales = 10500.00
      AND total_received = 2000.00
      AND difference = -8500.00
      AND reconciliation_version = 2
  ) THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Daily closing 15413c27 (2026-11-02, discrepancy -₦8,500.00) is missing or corrupted!';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.daily_closings
    WHERE id = 'cca82ba7-a20d-4008-8b96-5f85232ae25f'::uuid
      AND business_date = '2026-10-30'
      AND physical_cash_submitted = 10000.00
      AND expected_cash = 0.00
      AND cash_discrepancy = 10000.00
      AND status = 'submitted'
  ) THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Daily closing cca82ba7 (2026-10-30, discrepancy +₦10,000.00) is missing or corrupted!';
  END IF;

  SELECT count(*) INTO v_dc_count FROM public.daily_closings;
  IF v_dc_count <> 5 THEN
    RAISE EXCEPTION 'PRECONDITION VIOLATION: Expected 5 daily closings, found %', v_dc_count;
  END IF;

  RAISE NOTICE 'PRECONDITIONS, ALL 7 PAYMENTS (₦29,000.00), ALL 5 CLOSINGS & 9 SNAPSHOT HASHES FULLY VERIFIED: Ready to execute permanent clinical deletion.';
END;
$$;

-- -----------------------------------------------------------------------------
-- STEP 2: Minimal Schema Adjustment & Transaction Authorization on Payments
-- Allows payments to retain financial ledger integrity when clinical visits/patients are expunged.
-- Authorizes narrowly scoped foreign-key nullification during this transaction only.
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

-- Ensure fn_protect_payment_immutability supports exact-value transaction-authorized detachment
CREATE OR REPLACE FUNCTION public.fn_protect_payment_immutability()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_auth_patient_id UUID;
  v_auth_visit_id   UUID;
  v_auth_op         TEXT;
  v_patient_valid   BOOLEAN := false;
  v_visit_valid     BOOLEAN := false;
BEGIN
  -- Branch 1: INSERT Validation
  IF TG_OP = 'INSERT' THEN
    IF NEW.snapshot_status IS DISTINCT FROM 'open' THEN
      RAISE EXCEPTION 'State machine violation: New payments must be created with snapshot_status = ''open'''
        USING ERRCODE = '22023';
    END IF;

    IF NEW.closing_id IS NOT NULL THEN
      RAISE EXCEPTION 'State machine violation: New payments cannot be directly linked to a closing_id upon creation'
        USING ERRCODE = '22023';
    END IF;

    IF NEW.is_cancelled = true THEN
      RAISE EXCEPTION 'State machine violation: New payments cannot be directly created in cancelled status'
        USING ERRCODE = '22023';
    END IF;

    RETURN NEW;
  END IF;

  -- Branch 2: UPDATE Validation
  IF TG_OP = 'UPDATE' THEN
    -- Look up exact-value transaction authorization record
    IF EXISTS (
      SELECT 1 FROM information_schema.tables 
      WHERE table_schema = 'internal' AND table_name = 'payment_detachment_authorizations'
    ) THEN
      SELECT expected_patient_id, expected_visit_id, permitted_operation
      INTO v_auth_patient_id, v_auth_visit_id, v_auth_op
      FROM internal.payment_detachment_authorizations
      WHERE xact_id = pg_current_xact_id()::text 
        AND payment_id = OLD.id;
    END IF;

    -- Privilege and configuration validation:
    -- Whenever an authorization record exists (v_auth_op IS NOT NULL), strictly require BOTH:
    -- 1. Transaction-scoped configuration setting app.allow_payment_patient_detachment IS NOT DISTINCT FROM 'on'
    -- 2. Privileged caller role (service_role, postgres, supabase_admin, or superuser staff)
    -- If either requirement fails, authorization is unconditionally invalidated (v_auth_op := NULL).
    IF v_auth_op IS NOT NULL THEN
      IF current_setting('app.allow_payment_patient_detachment', true) IS DISTINCT FROM 'on'
         OR NOT (
           coalesce(auth.role(), '') = 'service_role' 
           OR SESSION_USER IN ('postgres', 'supabase_admin')
           OR (SELECT role FROM public.staff_profiles WHERE id = public.current_staff_id()) = 'superuser'
         ) THEN
        v_auth_op := NULL; -- Invalidate authorization if either condition fails
      END IF;
    END IF;

    -- Evaluate patient_id transition strictly
    IF OLD.patient_id IS NOT DISTINCT FROM NEW.patient_id THEN
      v_patient_valid := true; -- Unchanged
    ELSIF v_auth_op = 'DETACH' THEN
      -- Permit ONLY: exact original patient ID -> NULL
      IF OLD.patient_id IS NOT DISTINCT FROM v_auth_patient_id AND NEW.patient_id IS NULL THEN
        v_patient_valid := true;
      END IF;
    ELSIF v_auth_op = 'RESTORE' THEN
      -- Permit ONLY: NULL -> exact original patient ID
      IF OLD.patient_id IS NULL AND NEW.patient_id IS NOT DISTINCT FROM v_auth_patient_id THEN
        v_patient_valid := true;
      END IF;
    END IF;

    -- Evaluate visit_id transition strictly
    IF OLD.visit_id IS NOT DISTINCT FROM NEW.visit_id THEN
      v_visit_valid := true; -- Unchanged
    ELSIF v_auth_op = 'DETACH' THEN
      -- Permit ONLY: exact original visit ID -> NULL
      IF OLD.visit_id IS NOT DISTINCT FROM v_auth_visit_id AND NEW.visit_id IS NULL THEN
        v_visit_valid := true;
      END IF;
    ELSIF v_auth_op = 'RESTORE' THEN
      -- Permit ONLY: NULL -> exact original visit ID
      IF OLD.visit_id IS NULL AND NEW.visit_id IS NOT DISTINCT FROM v_auth_visit_id THEN
        v_visit_valid := true;
      END IF;
    END IF;

    -- Invariant A: Cancelled payments are permanently immutable
    IF OLD.is_cancelled = true THEN
      -- If exact-value transition is valid, verify all other 11 fields remain strictly immutable
      IF v_patient_valid AND v_visit_valid THEN
        IF (OLD.amount              IS DISTINCT FROM NEW.amount              OR
            OLD.payment_method      IS DISTINCT FROM NEW.payment_method      OR
            OLD.receiving_staff_id  IS DISTINCT FROM NEW.receiving_staff_id  OR
            OLD.business_date       IS DISTINCT FROM NEW.business_date       OR
            OLD.receipt_number      IS DISTINCT FROM NEW.receipt_number      OR
            OLD.snapshot_status     IS DISTINCT FROM NEW.snapshot_status     OR
            OLD.closing_id          IS DISTINCT FROM NEW.closing_id          OR
            OLD.is_cancelled        IS DISTINCT FROM NEW.is_cancelled        OR
            OLD.cancelled_at        IS DISTINCT FROM NEW.cancelled_at        OR
            OLD.cancelled_by        IS DISTINCT FROM NEW.cancelled_by        OR
            OLD.cancelled_reason    IS DISTINCT FROM NEW.cancelled_reason) THEN
          RAISE EXCEPTION 'Immutability violation: Cancelled payment % core attributes cannot be modified.', OLD.id
            USING ERRCODE = '22023';
        END IF;
        RETURN NEW;
      END IF;

      -- Standard strict invariant for cancelled payments:
      RAISE EXCEPTION 'Immutability violation: Cancelled payment % cannot be modified.', OLD.id
        USING ERRCODE = '22023';
    END IF;

    -- Invariant B: Closed payments cannot be reopened
    IF OLD.snapshot_status IN ('closed', 'legacy_closed') AND NEW.snapshot_status = 'open' THEN
      RAISE EXCEPTION 'State machine violation: Closed payment % cannot be reopened to open status.', OLD.id
        USING ERRCODE = '22023';
    END IF;

    -- Invariant C: Financial and structural immutability once created
    IF (OLD.amount             IS DISTINCT FROM NEW.amount             OR
        OLD.payment_method     IS DISTINCT FROM NEW.payment_method     OR
        OLD.receiving_staff_id IS DISTINCT FROM NEW.receiving_staff_id OR
        OLD.business_date      IS DISTINCT FROM NEW.business_date      OR
        OLD.receipt_number     IS DISTINCT FROM NEW.receipt_number) THEN
      RAISE EXCEPTION 'Immutability violation: Core financial attributes of payment % cannot be modified.', OLD.id
        USING ERRCODE = '22023';
    END IF;

    -- Patient and Visit Link Immutability:
    -- Protected against unauthorized modification.
    -- Permits ONLY exact-value authorized transitions (Original -> NULL or NULL -> Original).
    IF NOT v_patient_valid THEN
      RAISE EXCEPTION 'Immutability violation: Payment % patient_id transition is unauthorized or does not match authorized value.', OLD.id
        USING ERRCODE = '22023';
    END IF;

    IF NOT v_visit_valid THEN
      RAISE EXCEPTION 'Immutability violation: Payment % visit_id transition is unauthorized or does not match authorized value.', OLD.id
        USING ERRCODE = '22023';
    END IF;

    -- Invariant D: Closing link immutability once closed
    IF OLD.snapshot_status IN ('closed', 'legacy_closed') THEN
      IF OLD.closing_id IS DISTINCT FROM NEW.closing_id THEN
        RAISE EXCEPTION 'Immutability violation: Closing link on closed payment % cannot be modified.', OLD.id
          USING ERRCODE = '22023';
      END IF;
    END IF;

    -- Invariant E: Valid snapshot state transitions
    IF OLD.snapshot_status = 'open' AND NEW.snapshot_status = 'legacy_closed' THEN
      RAISE EXCEPTION 'State machine violation: Active payments cannot transition to legacy_closed status.'
        USING ERRCODE = '22023';
    END IF;

    IF OLD.snapshot_status = 'open' AND NEW.snapshot_status = 'closed' THEN
      IF NEW.closing_id IS NULL THEN
        RAISE EXCEPTION 'State machine violation: Closing payment % requires a valid closing_id.', OLD.id
          USING ERRCODE = '22023';
      END IF;
    END IF;

    -- Invariant F: Cancellation audit metadata freezing
    IF OLD.is_cancelled = false AND NEW.is_cancelled = true THEN
      IF NEW.cancelled_by IS NULL OR NEW.cancelled_reason IS NULL OR trim(NEW.cancelled_reason) = '' THEN
        RAISE EXCEPTION 'Cancellation validation error: Payment cancellation requires authorized staff and non-empty reason.'
          USING ERRCODE = '22023';
      END IF;
      IF NEW.cancelled_at IS NULL THEN
        NEW.cancelled_at := timezone('utc', now());
      END IF;
    END IF;

    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 2b. Authorization Table Compatibility Audit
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
  SELECT array_agg(a.attname::text ORDER BY array_position(c.conkey, a.attnum)) = ARRAY['xact_id', 'payment_id']::text[]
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

-- Register exact-value transaction authorization tokens for each payment linked to target legacy patients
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
  p.id,
  p.patient_id,
  p.visit_id,
  'DETACH',
  (SELECT id FROM public.staff_profiles WHERE role = 'superuser' LIMIT 1)
FROM public.payments p
WHERE p.patient_id IN (SELECT id FROM public._backup_pre_deletion_patients)
ON CONFLICT (xact_id, payment_id) DO UPDATE SET
  expected_patient_id = EXCLUDED.expected_patient_id,
  expected_visit_id   = EXCLUDED.expected_visit_id,
  permitted_operation = EXCLUDED.permitted_operation;

SELECT set_config('app.allow_payment_patient_detachment', 'on', true);

ALTER TABLE public.payments ALTER COLUMN patient_id DROP NOT NULL;
ALTER TABLE public.payments ALTER COLUMN visit_id DROP NOT NULL;

ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS payments_patient_id_fkey;
ALTER TABLE public.payments ADD CONSTRAINT payments_patient_id_fkey 
  FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE SET NULL;

ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS payments_visit_id_fkey;
ALTER TABLE public.payments ADD CONSTRAINT payments_visit_id_fkey 
  FOREIGN KEY (visit_id) REFERENCES public.patient_visits(id) ON DELETE SET NULL;

-- -----------------------------------------------------------------------------
-- STEP 3: Preserve Authentic Payment Notes (Zero Silent Rewriting)
-- Historical payment notes are retained exactly as authored.
-- Authentic notes contain zero patient PII:
--   REC-202611-5110A: 'Split Payment — Cash portion'
--   REC-202611-5110B: 'Split Payment — Transfer portion'
--   REC-202611-6085, REC-202611-4096, REC-202611-9119: NULL
-- No notes are rewritten or mutated during this transaction.
-- -----------------------------------------------------------------------------

-- -----------------------------------------------------------------------------
-- STEP 4: Permanently Delete Clinical History in Strict Dependency Order
-- -----------------------------------------------------------------------------

-- 4a. Delete test result revisions (if any)
DELETE FROM public.result_revisions
WHERE test_result_id IN (
  SELECT id FROM public.test_results
  WHERE patient_id IN (SELECT id FROM public._backup_pre_deletion_patients)
);

-- 4b. Delete released clinical test results
DELETE FROM public.test_results
WHERE patient_id IN (SELECT id FROM public._backup_pre_deletion_patients);

-- 4c. Delete clinical ordered tests
DELETE FROM public.ordered_tests
WHERE visit_id IN (
  SELECT id FROM public.patient_visits
  WHERE patient_id IN (SELECT id FROM public._backup_pre_deletion_patients)
);

-- 4d. Delete patient visit encounters
-- (payments.visit_id is automatically set to NULL via ON DELETE SET NULL)
DELETE FROM public.patient_visits
WHERE patient_id IN (SELECT id FROM public._backup_pre_deletion_patients);

-- 4e. Delete patient identity records
-- (payments.patient_id is automatically set to NULL via ON DELETE SET NULL)
DELETE FROM public.patients
WHERE id IN (SELECT id FROM public._backup_pre_deletion_patients);

-- 4f. Clear transaction-scoped payment detachment authorization token
DELETE FROM internal.payment_detachment_authorizations WHERE xact_id = pg_current_xact_id()::text;
SELECT set_config('app.allow_payment_patient_detachment', 'off', true);

-- -----------------------------------------------------------------------------
-- STEP 5: Post-Deletion Verification Assertions
-- Exhaustive pre-commit assertions comparing live state directly against snapshot tables.
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_pat_count INT;
  v_vis_count INT;
  v_ord_count INT;
  v_res_count INT;
  v_rev_count INT;

  -- Payments
  v_pay_count INT;
  v_pay_total NUMERIC(14,2);
  v_pay_cash NUMERIC(14,2);
  v_pay_transfer NUMERIC(14,2);
  v_missing_payments INT;
  v_unexpected_payments INT;
  v_duplicate_payments INT;
  v_corrupted_payment_fields INT;
  v_non_null_patients INT;
  v_non_null_visits INT;
  v_pii_detected INT;
  v_invalid_closing_refs INT;

  -- Transfer verifications
  v_snap_tv_count INT;
  v_live_tv_count INT;
  v_missing_transfers INT;
  v_unexpected_transfers INT;
  v_duplicate_transfers INT;
  v_corrupted_transfer_fields INT;
  v_unverified_transfers INT;
  v_cash_tv_links INT;
  v_receipt TEXT;
  v_tv_link_count INT;
  v_tv_status TEXT;

  -- Daily closings
  v_snap_dc_count INT;
  v_live_dc_count INT;
  v_missing_closings INT;
  v_unexpected_closings INT;
  v_duplicate_closings INT;
  v_corrupted_closing_fields INT;
  v_rec_closing UUID;
  v_disc_20261102 NUMERIC(14,2);
  v_disc_20261030 NUMERIC(14,2);
BEGIN
  -- ---------------------------------------------------------------------------
  -- 5a. Verify Complete Clinical Expungement
  -- ---------------------------------------------------------------------------
  SELECT count(*) INTO v_pat_count FROM public.patients;
  IF v_pat_count <> 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Expected 0 patients, found %', v_pat_count;
  END IF;

  SELECT count(*) INTO v_vis_count FROM public.patient_visits;
  IF v_vis_count <> 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Expected 0 visits, found %', v_vis_count;
  END IF;

  SELECT count(*) INTO v_ord_count FROM public.ordered_tests;
  IF v_ord_count <> 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Expected 0 ordered tests, found %', v_ord_count;
  END IF;

  SELECT count(*) INTO v_res_count FROM public.test_results;
  IF v_res_count <> 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Expected 0 test results, found %', v_res_count;
  END IF;

  SELECT count(*) INTO v_rev_count FROM public.result_revisions;
  IF v_rev_count <> 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Expected 0 result revisions, found %', v_rev_count;
  END IF;

  -- ---------------------------------------------------------------------------
  -- 5b. Exhaustive Payment Postconditions & Snapshot Comparison (7 Payments, ₦29,000.00)
  -- ---------------------------------------------------------------------------
  SELECT 
    count(*), 
    coalesce(sum(amount), 0.00),
    coalesce(sum(CASE WHEN payment_method = 'Cash' THEN amount ELSE 0 END), 0.00),
    coalesce(sum(CASE WHEN payment_method = 'Transfer' THEN amount ELSE 0 END), 0.00)
  INTO v_pay_count, v_pay_total, v_pay_cash, v_pay_transfer 
  FROM public.payments;

  IF v_pay_count <> 7 OR v_pay_total <> 29000.00 OR v_pay_cash <> 12750.00 OR v_pay_transfer <> 16250.00 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Expected 7 payments totaling ₦29,000.00 (Cash ₦12,750.00, Transfer ₦16,250.00), found % totaling ₦% (Cash ₦%, Transfer ₦%)', 
      v_pay_count, v_pay_total, v_pay_cash, v_pay_transfer;
  END IF;

  -- Missing, unexpected, and duplicate ID guards
  SELECT count(*) INTO v_missing_payments
  FROM public._audit_pre_deletion_financial_snapshot snap
  LEFT JOIN public.payments live ON snap.id = live.id
  WHERE live.id IS NULL;

  IF v_missing_payments > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: % payment(s) from snapshot are missing in live table!', v_missing_payments;
  END IF;

  SELECT count(*) INTO v_unexpected_payments
  FROM public.payments live
  LEFT JOIN public._audit_pre_deletion_financial_snapshot snap ON live.id = snap.id
  WHERE snap.id IS NULL;

  IF v_unexpected_payments > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Found % unexpected payment(s) not in snapshot!', v_unexpected_payments;
  END IF;

  SELECT count(*) - count(DISTINCT id) INTO v_duplicate_payments FROM public.payments;
  IF v_duplicate_payments > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Found % duplicate payment ID(s) in live table!', v_duplicate_payments;
  END IF;

  -- Exhaustive field-by-field comparison for all 14 unchanged payment fields
  SELECT count(*) INTO v_corrupted_payment_fields
  FROM public._audit_pre_deletion_financial_snapshot snap
  JOIN public.payments live ON snap.id = live.id
  WHERE snap.receipt_number         IS DISTINCT FROM live.receipt_number
     OR snap.amount                 IS DISTINCT FROM live.amount
     OR snap.payment_method         IS DISTINCT FROM live.payment_method
     OR snap.receiving_staff_id     IS DISTINCT FROM live.receiving_staff_id
     OR snap.receiving_staff_name   IS DISTINCT FROM live.receiving_staff_name
     OR snap.business_date          IS DISTINCT FROM live.business_date
     OR snap.notes                  IS DISTINCT FROM live.notes
     OR snap.is_cancelled           IS DISTINCT FROM live.is_cancelled
     OR snap.cancelled_reason       IS DISTINCT FROM live.cancelled_reason
     OR snap.cancelled_by           IS DISTINCT FROM live.cancelled_by
     OR snap.cancelled_at           IS DISTINCT FROM live.cancelled_at
     OR snap.created_at             IS DISTINCT FROM live.created_at
     OR snap.snapshot_status        IS DISTINCT FROM live.snapshot_status
     OR snap.closing_id             IS DISTINCT FROM live.closing_id;

  IF v_corrupted_payment_fields > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: % payment(s) have corrupted fields compared to pre-deletion snapshot!', v_corrupted_payment_fields;
  END IF;

  -- Verify patient_id and visit_id are decoupled to NULL on all 7 payments
  SELECT count(*) INTO v_non_null_patients FROM public.payments WHERE patient_id IS NOT NULL;
  IF v_non_null_patients <> 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: % payments retain non-null patient_id!', v_non_null_patients;
  END IF;

  SELECT count(*) INTO v_non_null_visits FROM public.payments WHERE visit_id IS NOT NULL;
  IF v_non_null_visits <> 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: % payments retain non-null visit_id!', v_non_null_visits;
  END IF;

  -- Verify ZERO PII in payment notes and authentic note preservation
  SELECT count(*) INTO v_pii_detected
  FROM public.payments
  WHERE notes ~* '(Doctor Isa|Isa|Mohammed Bukar Kajidu|Bukar Kajidu|LAB-2026-1001|LAB-2026-1002|08031234567|08039876543)';
  IF v_pii_detected > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: % payment(s) retain actual legacy patient PII in notes!', v_pii_detected;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.payments 
    WHERE receipt_number = 'REC-202611-5110A' 
      AND notes = 'Split Payment — Cash portion'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.payments 
    WHERE receipt_number = 'REC-202611-5110B' 
      AND notes = 'Split Payment — Transfer portion'
  ) THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Authentic split payment notes were unexpectedly altered!';
  END IF;

  -- Verify REC-202611-9119 remains linked to daily closing 15413c27...
  SELECT closing_id INTO v_rec_closing
  FROM public.payments
  WHERE receipt_number = 'REC-202611-9119';

  IF v_rec_closing IS DISTINCT FROM '15413c27-d75c-444a-a2f8-3fde34224ed1'::uuid THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Payment REC-202611-9119 lost its daily closing link to 15413c27! Found: %', v_rec_closing;
  END IF;

  -- Valid closing references guard: any non-null closing_id must reference an existing daily closing
  SELECT count(*) INTO v_invalid_closing_refs
  FROM public.payments p
  LEFT JOIN public.daily_closings dc ON p.closing_id = dc.id
  WHERE p.closing_id IS NOT NULL AND dc.id IS NULL;

  IF v_invalid_closing_refs > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Found % payment(s) referencing non-existent daily closings!', v_invalid_closing_refs;
  END IF;

  -- ---------------------------------------------------------------------------
  -- 5c. Exhaustive Transfer Verification Postconditions (4 Records, All Verified)
  -- ---------------------------------------------------------------------------
  SELECT count(*) INTO v_snap_tv_count FROM public._audit_pre_deletion_transfer_snapshot;
  SELECT count(*) INTO v_live_tv_count FROM public.transfer_verifications;

  IF v_snap_tv_count <> 4 OR v_live_tv_count <> 4 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Transfer verification count mismatch! Snapshot has %, Live has % (expected 4)',
      v_snap_tv_count, v_live_tv_count;
  END IF;

  SELECT count(*) INTO v_missing_transfers
  FROM public._audit_pre_deletion_transfer_snapshot snap
  LEFT JOIN public.transfer_verifications live ON snap.id = live.id
  WHERE live.id IS NULL;

  IF v_missing_transfers > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: % transfer verification(s) missing in live table!', v_missing_transfers;
  END IF;

  SELECT count(*) INTO v_unexpected_transfers
  FROM public.transfer_verifications live
  LEFT JOIN public._audit_pre_deletion_transfer_snapshot snap ON live.id = snap.id
  WHERE snap.id IS NULL;

  IF v_unexpected_transfers > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Found % unexpected transfer verification(s)!', v_unexpected_transfers;
  END IF;

  SELECT count(*) - count(DISTINCT id) INTO v_duplicate_transfers FROM public.transfer_verifications;
  IF v_duplicate_transfers > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Found % duplicate transfer verification ID(s)!', v_duplicate_transfers;
  END IF;

  -- Compare all 10 fields (id via JOIN, 9 data fields)
  SELECT count(*) INTO v_corrupted_transfer_fields
  FROM public._audit_pre_deletion_transfer_snapshot snap
  JOIN public.transfer_verifications live ON snap.id = live.id
  WHERE snap.payment_id     IS DISTINCT FROM live.payment_id
     OR snap.status         IS DISTINCT FROM live.status
     OR snap.verified_by    IS DISTINCT FROM live.verified_by
     OR snap.verifier_name  IS DISTINCT FROM live.verifier_name
     OR snap.verified_at    IS DISTINCT FROM live.verified_at
     OR snap.bank_reference IS DISTINCT FROM live.bank_reference
     OR snap.notes          IS DISTINCT FROM live.notes
     OR snap.created_at     IS DISTINCT FROM live.created_at
     OR snap.updated_at     IS DISTINCT FROM live.updated_at;

  IF v_corrupted_transfer_fields > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: % transfer verification(s) have corrupted fields!', v_corrupted_transfer_fields;
  END IF;

  SELECT count(*) INTO v_unverified_transfers FROM public.transfer_verifications WHERE status <> 'verified';
  IF v_unverified_transfers > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Found % transfer verification(s) with status <> ''verified''!', v_unverified_transfers;
  END IF;

  -- Exact 1-to-1 linkage for each of the 4 transfer receipts
  FOREACH v_receipt IN ARRAY ARRAY['REC-202611-5110B', 'REC-202611-6085', 'REC-202611-4096', 'REC-202611-9220']
  LOOP
    SELECT count(*), coalesce(min(tv.status), 'missing')
    INTO v_tv_link_count, v_tv_status
    FROM public.transfer_verifications tv
    JOIN public.payments p ON tv.payment_id = p.id
    WHERE p.receipt_number = v_receipt;

    IF v_tv_link_count <> 1 THEN
      RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Transfer receipt % does not have exactly 1 verification record! Found: %',
        v_receipt, v_tv_link_count;
    END IF;

    IF v_tv_status <> 'verified' THEN
      RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Transfer receipt % verification status is % (expected ''verified'')!',
        v_receipt, v_tv_status;
    END IF;
  END LOOP;

  -- Zero cash links guard
  SELECT count(*) INTO v_cash_tv_links
  FROM public.transfer_verifications tv
  JOIN public.payments p ON tv.payment_id = p.id
  WHERE p.payment_method = 'Cash';

  IF v_cash_tv_links > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Found % transfer verification(s) linked to Cash payments!', v_cash_tv_links;
  END IF;

  -- ---------------------------------------------------------------------------
  -- 5d. Exhaustive Daily Closing Postconditions (5 Closings, All 19 Fields)
  -- ---------------------------------------------------------------------------
  SELECT count(*) INTO v_snap_dc_count FROM public._audit_pre_deletion_closings_snapshot;
  SELECT count(*) INTO v_live_dc_count FROM public.daily_closings;

  IF v_snap_dc_count <> 5 OR v_live_dc_count <> 5 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Daily closing count mismatch! Snapshot has %, Live has % (expected 5)',
      v_snap_dc_count, v_live_dc_count;
  END IF;

  SELECT count(*) INTO v_missing_closings
  FROM public._audit_pre_deletion_closings_snapshot snap
  LEFT JOIN public.daily_closings live ON snap.id = live.id
  WHERE live.id IS NULL;

  IF v_missing_closings > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: % daily closing(s) missing in live table!', v_missing_closings;
  END IF;

  SELECT count(*) INTO v_unexpected_closings
  FROM public.daily_closings live
  LEFT JOIN public._audit_pre_deletion_closings_snapshot snap ON live.id = snap.id
  WHERE snap.id IS NULL;

  IF v_unexpected_closings > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Found % unexpected daily closing(s)!', v_unexpected_closings;
  END IF;

  SELECT count(*) - count(DISTINCT id) INTO v_duplicate_closings FROM public.daily_closings;
  IF v_duplicate_closings > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Found % duplicate daily closing ID(s)!', v_duplicate_closings;
  END IF;

  -- Compare all 19 fields (id via JOIN, 18 reconciliation fields)
  SELECT count(*) INTO v_corrupted_closing_fields
  FROM public._audit_pre_deletion_closings_snapshot snap
  JOIN public.daily_closings live ON snap.id = live.id
  WHERE snap.staff_id                   IS DISTINCT FROM live.staff_id
     OR snap.staff_name                 IS DISTINCT FROM live.staff_name
     OR snap.business_date              IS DISTINCT FROM live.business_date
     OR snap.physical_cash_submitted    IS DISTINCT FROM live.physical_cash_submitted
     OR snap.transfer_amount_submitted  IS DISTINCT FROM live.transfer_amount_submitted
     OR snap.expected_cash              IS DISTINCT FROM live.expected_cash
     OR snap.expected_transfer          IS DISTINCT FROM live.expected_transfer
     OR snap.total_sales                IS DISTINCT FROM live.total_sales
     OR snap.total_received             IS DISTINCT FROM live.total_received
     OR snap.difference                 IS DISTINCT FROM live.difference
     OR snap.cash_discrepancy           IS DISTINCT FROM live.cash_discrepancy
     OR snap.reconciliation_version     IS DISTINCT FROM live.reconciliation_version
     OR snap.status                     IS DISTINCT FROM live.status
     OR snap.reviewed_by                IS DISTINCT FROM live.reviewed_by
     OR snap.reviewer_name              IS DISTINCT FROM live.reviewer_name
     OR snap.reviewed_at                IS DISTINCT FROM live.reviewed_at
     OR snap.review_notes               IS DISTINCT FROM live.review_notes
     OR snap.submitted_at               IS DISTINCT FROM live.submitted_at;

  IF v_corrupted_closing_fields > 0 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: % daily closing(s) have altered reconciliation fields!', v_corrupted_closing_fields;
  END IF;

  -- Specific historical discrepancies preservation assertions
  SELECT cash_discrepancy INTO v_disc_20261102
  FROM public.daily_closings
  WHERE id = '15413c27-d75c-444a-a2f8-3fde34224ed1'::uuid;

  IF v_disc_20261102 <> -8500.00 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Closing 15413c27 discrepancy corrupted! Expected -8500.00, found %', v_disc_20261102;
  END IF;

  SELECT cash_discrepancy INTO v_disc_20261030
  FROM public.daily_closings
  WHERE id = 'cca82ba7-a20d-4008-8b96-5f85232ae25f'::uuid;

  IF v_disc_20261030 <> 10000.00 THEN
    RAISE EXCEPTION 'POST-DELETION ASSERTION FAILED: Closing cca82ba7 discrepancy corrupted! Expected +10000.00, found %', v_disc_20261030;
  END IF;

  RAISE NOTICE '================================================================';
  RAISE NOTICE 'ALL POST-DELETION ASSERTIONS & SNAPSHOT COMPARISONS PASSED (100%%):';
  RAISE NOTICE '- Clinical history permanently expunged (0 patients, 0 visits, 0 tests, 0 results, 0 revisions).';
  RAISE NOTICE '- All 7 payments verified against pre-deletion snapshot (₦29,000.00: Cash ₦12,750.00, Transfer ₦16,250.00).';
  RAISE NOTICE '- All 14 unchanged payment fields identical; patient_id & visit_id decoupled to NULL.';
  RAISE NOTICE '- Authentic split notes preserved; zero legacy patient PII detected in notes.';
  RAISE NOTICE '- All 4 transfer verifications verified against snapshot (all 10 fields, all verified, 1-to-1 links, 0 cash links).';
  RAISE NOTICE '- All 5 daily closings verified against snapshot (all 19 fields; -₦8,500 and +₦10,000 discrepancies preserved).';
  RAISE NOTICE '- REC-202611-9119 link to closing 15413c27 verified.';
  RAISE NOTICE '================================================================';
END;
$$;

-- -----------------------------------------------------------------------------
-- STEP 6: Audit Log
-- -----------------------------------------------------------------------------
INSERT INTO public.audit_logs (
  action,
  entity_type,
  entity_id,
  staff_id,
  staff_name,
  new_values,
  created_at
) VALUES (
  'PERMANENT_DELETION_LEGACY_PATIENTS',
  'patients',
  'permanent_expunge_1001_1002',
  (SELECT id FROM public.staff_profiles WHERE role = 'superuser' LIMIT 1),
  'System Administrator',
  jsonb_build_object(
    'deleted_patients', (SELECT jsonb_agg(id::text) FROM public._backup_pre_deletion_patients),
    'deleted_visits_count', 6,
    'deleted_ordered_tests_count', 8,
    'deleted_results_count', 4,
    'preserved_payments_count', 7,
    'preserved_payments_total', 29000.00,
    'preserved_daily_closings_count', 5,
    'reason', 'Permanent expungement of training patient identity and clinical history per client directive'
  ),
  timezone('utc', now())
);

COMMIT;
