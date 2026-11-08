-- =============================================================================
-- Script: scripts/capture_pre_deletion_clinical_backup.sql
-- Description:
--   Creates immutable snapshot backup tables of all legacy clinical data
--   (patients, visits, ordered tests, results, revisions) AND lab_settings
--   BEFORE any deletion occurs.
--   Enforces canonical JSONB SHA-256 integrity hashing across every source column,
--   aborts if snapshot tables or manifest records already exist, and revokes DML.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. Concurrency Protection & Deterministic Write-Blocking Locks
-- Set local lock_timeout to 10s to safely abort if locks cannot be acquired.
-- Acquire write-blocking locks in deterministic alphabetical order immediately
-- after BEGIN and before any existence checks or source-table reads.
--
-- Concurrency & Lock Modes:
-- Uses SHARE ROW EXCLUSIVE on all 6 clinical and settings source tables:
--   - lab_settings, ordered_tests, patient_visits, patients, result_revisions, test_results
-- PostgreSQL Table Lock Semantics:
-- - SHARE ROW EXCLUSIVE blocks conflicting ordinary DML table locks, including ROW EXCLUSIVE
--   (preventing concurrent INSERT, UPDATE, and DELETE operations).
-- - It is compatible with ACCESS SHARE and ROW SHARE table locks.
-- - Therefore, ordinary SELECT and SELECT FOR UPDATE can proceed at the table-lock level.
-- - Existing row-level locks may still cause a transaction to wait when it later attempts
--   to modify a locked row.
-- - The transaction's 10-second lock_timeout provides a bounded failure mechanism.
-- Guarantees atomicity and consistent snapshot state across all tables.
-- -----------------------------------------------------------------------------
SET LOCAL lock_timeout = '10s';

LOCK TABLE public.lab_settings IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.ordered_tests IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.patient_visits IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.patients IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.result_revisions IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.test_results IN SHARE ROW EXCLUSIVE MODE;

-- -----------------------------------------------------------------------------
-- 1. Existence Guard: Abort if snapshot tables already exist
-- Prevents accidental overwrite of existing backup data.
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_table TEXT;
  v_rows  INT;
  v_captured_at TIMESTAMPTZ;
BEGIN
  FOR v_table IN 
    SELECT table_name FROM information_schema.tables 
    WHERE table_schema = 'public' 
      AND table_name IN (
        '_backup_pre_deletion_patients',
        '_backup_pre_deletion_visits',
        '_backup_pre_deletion_ordered_tests',
        '_backup_pre_deletion_results',
        '_backup_pre_deletion_result_revisions',
        '_migration_backup_lab_settings'
      )
  LOOP
    EXECUTE format('SELECT count(*), min(backed_up_at) FROM public.%I', v_table)
    INTO v_rows, v_captured_at;

    RAISE EXCEPTION 'SNAPSHOT CAPTURE ABORTED: Table public.% already exists with % row(s) captured at %. '
                    'Snapshot tables are write-once to prevent accidental overwrite of previous recovery data. '
                    'To recapture, an administrator must explicitly drop or archive existing snapshot tables.',
                    v_table, v_rows, coalesce(v_captured_at::text, 'unknown');
  END LOOP;
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. Manifest Guard: Abort if manifest entries already exist
-- Prevents silent reuse or overwriting of existing cryptographic manifest.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public._snapshot_integrity_manifest (
  table_name TEXT PRIMARY KEY,
  row_count INT NOT NULL,
  canonical_hash TEXT NOT NULL,
  source_columns TEXT[] NOT NULL,
  captured_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now())
);

DO $$
DECLARE
  v_manifest_conflicts INT;
BEGIN
  SELECT count(*) INTO v_manifest_conflicts
  FROM public._snapshot_integrity_manifest
  WHERE table_name IN (
    '_backup_pre_deletion_patients',
    '_backup_pre_deletion_visits',
    '_backup_pre_deletion_ordered_tests',
    '_backup_pre_deletion_results',
    '_backup_pre_deletion_result_revisions',
    '_migration_backup_lab_settings'
  );

  IF v_manifest_conflicts > 0 THEN
    RAISE EXCEPTION 'SNAPSHOT CAPTURE ABORTED: _snapshot_integrity_manifest already contains % active entry/entries for clinical/settings tables. '
                    'Manifest entries cannot be silently reused or overwritten.', v_manifest_conflicts;
  END IF;
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Capture Snapshot Tables
-- Captures all source columns plus backed_up_at provenance metadata.
-- -----------------------------------------------------------------------------
CREATE TABLE public._backup_pre_deletion_patients AS
SELECT 
  id, patient_number, full_name, date_of_birth, age_years, gender, phone, email, 
  address, emergency_contact, created_by, created_at, updated_at, age_category,
  current_timestamp AS backed_up_at
FROM public.patients
WHERE id IN ('8f419b26-b6cc-489f-b393-5fd8dd365682'::uuid, '8dcdbadf-177e-46d6-b630-15b7a936d152'::uuid)
   OR patient_number IN ('LAB-2026-1001', 'LAB-2026-1002');

CREATE TABLE public._backup_pre_deletion_visits AS
SELECT 
  id, visit_number, patient_id, visit_date, status, total_amount, paid_amount, 
  balance_amount, notes, created_by, created_at, updated_at, nonce, payload_hash,
  current_timestamp AS backed_up_at
FROM public.patient_visits
WHERE patient_id IN (SELECT id FROM public._backup_pre_deletion_patients);

CREATE TABLE public._backup_pre_deletion_ordered_tests AS
SELECT 
  ot.id, ot.visit_id, ot.test_id, ot.test_code, ot.test_name, ot.price_snapshot, 
  ot.status, ot.ordering_staff_id, ot.cancelled_reason, ot.created_at, ot.updated_at,
  current_timestamp AS backed_up_at
FROM public.ordered_tests ot
WHERE ot.visit_id IN (SELECT id FROM public._backup_pre_deletion_visits);

CREATE TABLE public._backup_pre_deletion_results AS
SELECT 
  id, ordered_test_id, visit_id, patient_id, result_value, reference_range_used, 
  unit, clinical_notes, status, performed_by, reviewed_by, approved_at, 
  released_by, released_at, created_at, updated_at, performer_name, reviewer_name, releaser_name,
  current_timestamp AS backed_up_at
FROM public.test_results
WHERE patient_id IN (SELECT id FROM public._backup_pre_deletion_patients);

CREATE TABLE public._backup_pre_deletion_result_revisions AS
SELECT 
  rr.id, rr.test_result_id, rr.revision_number, rr.previous_value, rr.new_value, 
  rr.reason_for_amendment, rr.amended_by, rr.created_at, rr.amender_name,
  current_timestamp AS backed_up_at
FROM public.result_revisions rr
WHERE rr.test_result_id IN (SELECT id FROM public._backup_pre_deletion_results);

-- Guarded capture of live lab_settings before deletion
CREATE TABLE public._migration_backup_lab_settings AS
SELECT 
  id, lab_name, lab_logo_url, lab_address, lab_phone, lab_email, currency_symbol, 
  next_patient_seq, patient_number_prefix, patient_number_format, created_at, updated_at,
  current_timestamp AS backed_up_at
FROM public.lab_settings
WHERE id = 'default';

-- -----------------------------------------------------------------------------
-- 4. Verify Row Counts and Primary Key Uniqueness
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_pat INT; v_uniq_pat INT;
  v_vis INT; v_uniq_vis INT;
  v_ord INT;
  v_res INT;
  v_rev INT;
  v_set INT;
BEGIN
  SELECT count(*), count(DISTINCT id) INTO v_pat, v_uniq_pat FROM public._backup_pre_deletion_patients;
  IF v_pat <> 2 OR v_uniq_pat <> 2 THEN
    RAISE EXCEPTION 'CLINICAL BACKUP FAILED: Expected 2 unique patients, backed up % (unique %)', v_pat, v_uniq_pat;
  END IF;

  SELECT count(*), count(DISTINCT id) INTO v_vis, v_uniq_vis FROM public._backup_pre_deletion_visits;
  IF v_vis <> 5 OR v_uniq_vis <> 5 THEN
    RAISE EXCEPTION 'CLINICAL BACKUP FAILED: Expected 5 unique visits, backed up % (unique %)', v_vis, v_uniq_vis;
  END IF;

  SELECT count(*) INTO v_ord FROM public._backup_pre_deletion_ordered_tests;
  IF v_ord <> 7 THEN
    RAISE EXCEPTION 'CLINICAL BACKUP FAILED: Expected 7 ordered tests, backed up %', v_ord;
  END IF;

  SELECT count(*) INTO v_res FROM public._backup_pre_deletion_results;
  IF v_res <> 3 THEN
    RAISE EXCEPTION 'CLINICAL BACKUP FAILED: Expected 3 results, backed up %', v_res;
  END IF;

  SELECT count(*) INTO v_rev FROM public._backup_pre_deletion_result_revisions;

  SELECT count(*) INTO v_set FROM public._migration_backup_lab_settings;
  IF v_set <> 1 THEN
    RAISE EXCEPTION 'SETTINGS BACKUP FAILED: Expected 1 lab_settings row, backed up %', v_set;
  END IF;

  RAISE NOTICE 'SNAPSHOT CAPTURED: 2 patients, 5 visits, 7 ordered tests, 3 results, % revisions, 1 lab_settings row.', v_rev;
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. Canonical SHA-256 Integrity Manifest
-- Uses typed JSONB array serialization: jsonb_agg(jsonb_build_array(...) ORDER BY id).
-- Strictly avoids delimiters, collision sentinels, or newline dependencies.
-- Hashes every source data column explicitly.
-- -----------------------------------------------------------------------------
INSERT INTO public._snapshot_integrity_manifest (table_name, row_count, canonical_hash, source_columns, captured_at)
VALUES 
  (
    '_backup_pre_deletion_patients',
    (SELECT count(*)::int FROM public._backup_pre_deletion_patients),
    (
      SELECT encode(sha256(convert_to(
        coalesce(
          jsonb_agg(
            jsonb_build_array(
              id, patient_number, full_name, date_of_birth, age_years, gender, 
              phone, email, address, emergency_contact, created_by, 
              created_at, updated_at, age_category
            ) ORDER BY id
          )::text,
          '[]'
        ),
        'UTF8'
      )), 'hex')
      FROM public._backup_pre_deletion_patients
    ),
    ARRAY['id', 'patient_number', 'full_name', 'date_of_birth', 'age_years', 'gender', 'phone', 'email', 'address', 'emergency_contact', 'created_by', 'created_at', 'updated_at', 'age_category'],
    timezone('utc', now())
  ),
  (
    '_backup_pre_deletion_visits',
    (SELECT count(*)::int FROM public._backup_pre_deletion_visits),
    (
      SELECT encode(sha256(convert_to(
        coalesce(
          jsonb_agg(
            jsonb_build_array(
              id, visit_number, patient_id, visit_date, status, total_amount, 
              paid_amount, balance_amount, notes, created_by, created_at, updated_at,
              nonce, payload_hash
            ) ORDER BY id
          )::text,
          '[]'
        ),
        'UTF8'
      )), 'hex')
      FROM public._backup_pre_deletion_visits
    ),
    ARRAY['id', 'visit_number', 'patient_id', 'visit_date', 'status', 'total_amount', 'paid_amount', 'balance_amount', 'notes', 'created_by', 'created_at', 'updated_at', 'nonce', 'payload_hash'],
    timezone('utc', now())
  ),
  (
    '_backup_pre_deletion_ordered_tests',
    (SELECT count(*)::int FROM public._backup_pre_deletion_ordered_tests),
    (
      SELECT encode(sha256(convert_to(
        coalesce(
          jsonb_agg(
            jsonb_build_array(
              id, visit_id, test_id, test_code, test_name, price_snapshot, status,
              ordering_staff_id, cancelled_reason, created_at, updated_at
            ) ORDER BY id
          )::text,
          '[]'
        ),
        'UTF8'
      )), 'hex')
      FROM public._backup_pre_deletion_ordered_tests
    ),
    ARRAY['id', 'visit_id', 'test_id', 'test_code', 'test_name', 'price_snapshot', 'status', 'ordering_staff_id', 'cancelled_reason', 'created_at', 'updated_at'],
    timezone('utc', now())
  ),
  (
    '_backup_pre_deletion_results',
    (SELECT count(*)::int FROM public._backup_pre_deletion_results),
    (
      SELECT encode(sha256(convert_to(
        coalesce(
          jsonb_agg(
            jsonb_build_array(
              id, ordered_test_id, visit_id, patient_id, result_value, 
              reference_range_used, unit, clinical_notes, status, performed_by, 
              reviewed_by, approved_at, released_by, 
              released_at, created_at, updated_at,
              performer_name, reviewer_name, releaser_name
            ) ORDER BY id
          )::text,
          '[]'
        ),
        'UTF8'
      )), 'hex')
      FROM public._backup_pre_deletion_results
    ),
    ARRAY['id', 'ordered_test_id', 'visit_id', 'patient_id', 'result_value', 'reference_range_used', 'unit', 'clinical_notes', 'status', 'performed_by', 'reviewed_by', 'approved_at', 'released_by', 'released_at', 'created_at', 'updated_at', 'performer_name', 'reviewer_name', 'releaser_name'],
    timezone('utc', now())
  ),
  (
    '_backup_pre_deletion_result_revisions',
    (SELECT count(*)::int FROM public._backup_pre_deletion_result_revisions),
    (
      SELECT encode(sha256(convert_to(
        coalesce(
          jsonb_agg(
            jsonb_build_array(
              id, test_result_id, revision_number, previous_value, new_value, 
              reason_for_amendment, amended_by, created_at, amender_name
            ) ORDER BY id
          )::text,
          '[]'
        ),
        'UTF8'
      )), 'hex')
      FROM public._backup_pre_deletion_result_revisions
    ),
    ARRAY['id', 'test_result_id', 'revision_number', 'previous_value', 'new_value', 'reason_for_amendment', 'amended_by', 'created_at', 'amender_name'],
    timezone('utc', now())
  ),
  (
    '_migration_backup_lab_settings',
    (SELECT count(*)::int FROM public._migration_backup_lab_settings),
    (
      SELECT encode(sha256(convert_to(
        coalesce(
          jsonb_agg(
            jsonb_build_array(
              id, lab_name, lab_logo_url, lab_address, lab_phone, lab_email, 
              currency_symbol, next_patient_seq, patient_number_prefix, 
              patient_number_format, created_at, updated_at
            ) ORDER BY id
          )::text,
          '[]'
        ),
        'UTF8'
      )), 'hex')
      FROM public._migration_backup_lab_settings
    ),
    ARRAY['id', 'lab_name', 'lab_logo_url', 'lab_address', 'lab_phone', 'lab_email', 'currency_symbol', 'next_patient_seq', 'patient_number_prefix', 'patient_number_format', 'created_at', 'updated_at'],
    timezone('utc', now())
  );

-- -----------------------------------------------------------------------------
-- 6. Access Restriction & Row Level Security Lockdown
-- -----------------------------------------------------------------------------
ALTER TABLE public._backup_pre_deletion_patients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public._backup_pre_deletion_visits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public._backup_pre_deletion_ordered_tests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public._backup_pre_deletion_results ENABLE ROW LEVEL SECURITY;
ALTER TABLE public._backup_pre_deletion_result_revisions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public._migration_backup_lab_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public._snapshot_integrity_manifest ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public._backup_pre_deletion_patients FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public._backup_pre_deletion_visits FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public._backup_pre_deletion_ordered_tests FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public._backup_pre_deletion_results FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public._backup_pre_deletion_result_revisions FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public._migration_backup_lab_settings FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public._snapshot_integrity_manifest FROM PUBLIC, anon, authenticated;

GRANT SELECT ON TABLE public._backup_pre_deletion_patients TO service_role;
GRANT SELECT ON TABLE public._backup_pre_deletion_visits TO service_role;
GRANT SELECT ON TABLE public._backup_pre_deletion_ordered_tests TO service_role;
GRANT SELECT ON TABLE public._backup_pre_deletion_results TO service_role;
GRANT SELECT ON TABLE public._backup_pre_deletion_result_revisions TO service_role;
GRANT SELECT ON TABLE public._migration_backup_lab_settings TO service_role;
GRANT SELECT ON TABLE public._snapshot_integrity_manifest TO service_role;

COMMIT;
