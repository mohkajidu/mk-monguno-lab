-- =============================================================================
-- Script: scripts/capture_financial_ledger_snapshot.sql
-- Description:
--   Captures an immutable, complete comparison snapshot of all 7 existing payments (₦29,000.00),
--   their 4 transfer verification records (all verified), and all 5 daily closings BEFORE deletion.
--   Enforces canonical JSONB SHA-256 integrity hashing across every source column,
--   aborts if snapshot tables or manifest records already exist, and revokes DML.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. Concurrency Protection & Deterministic Write-Blocking Locks
-- Set isolation to REPEATABLE READ immediately after BEGIN and before any other query.
-- Acquire write-blocking SHARE locks on public.daily_closings, public.payments,
-- and public.transfer_verifications in deterministic alphabetical order.
-- Sets a 5-second lock_timeout to safely abort if locks cannot be acquired.
-- Locks remain held through COMMIT.
-- -----------------------------------------------------------------------------
SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;
SET LOCAL lock_timeout = '5s';

LOCK TABLE public.daily_closings IN SHARE MODE;
LOCK TABLE public.payments IN SHARE MODE;
LOCK TABLE public.transfer_verifications IN SHARE MODE;

-- -----------------------------------------------------------------------------
-- 1. Existence Guard: Abort if snapshot tables already exist
-- Prevents accidental overwrite of existing financial snapshot data.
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
        '_audit_pre_deletion_financial_snapshot',
        '_audit_pre_deletion_transfer_snapshot',
        '_audit_pre_deletion_closings_snapshot'
      )
  LOOP
    EXECUTE format('SELECT count(*), min(snapshot_captured_at) FROM public.%I', v_table)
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
    '_audit_pre_deletion_financial_snapshot',
    '_audit_pre_deletion_transfer_snapshot',
    '_audit_pre_deletion_closings_snapshot'
  );

  IF v_manifest_conflicts > 0 THEN
    RAISE EXCEPTION 'SNAPSHOT CAPTURE ABORTED: _snapshot_integrity_manifest already contains % active entry/entries for financial tables. '
                    'Manifest entries cannot be silently reused or overwritten.', v_manifest_conflicts;
  END IF;
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Capture Complete Financial Snapshot Tables
-- Captures all source columns plus snapshot_captured_at provenance metadata.
-- -----------------------------------------------------------------------------
CREATE TABLE public._audit_pre_deletion_financial_snapshot AS
SELECT 
  id, receipt_number, visit_id, patient_id, amount, payment_method, 
  receiving_staff_id, receiving_staff_name, business_date, notes, 
  is_cancelled, cancelled_reason, cancelled_by, cancelled_at, created_at, snapshot_status, closing_id,
  current_timestamp AS snapshot_captured_at
FROM public.payments;

CREATE TABLE public._audit_pre_deletion_transfer_snapshot AS
SELECT 
  id, payment_id, status, verified_by, verifier_name, verified_at, 
  bank_reference, notes, created_at, updated_at,
  current_timestamp AS snapshot_captured_at
FROM public.transfer_verifications;

CREATE TABLE public._audit_pre_deletion_closings_snapshot AS
SELECT 
  id, staff_id, staff_name, business_date, physical_cash_submitted, 
  transfer_amount_submitted, expected_cash, expected_transfer, total_sales, 
  total_received, difference, cash_discrepancy, reconciliation_version, 
  status, reviewed_by, reviewer_name, reviewed_at, review_notes, submitted_at,
  current_timestamp AS snapshot_captured_at
FROM public.daily_closings;

-- -----------------------------------------------------------------------------
-- 4. Verify Snapshot Completeness, PK Uniqueness & Exact Transfer-Verification Links
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_pay_count INT; v_pay_uniq INT; v_pay_total NUMERIC(14,2);
  v_pay_cash NUMERIC(14,2); v_pay_transfer NUMERIC(14,2);
  v_tv_count INT; v_tv_uniq INT; v_tv_verified INT;
  v_dc_count INT; v_dc_uniq INT;
  v_duplicate_tv_links INT;
  v_cash_tv_links INT;
  v_unexpected_tvs INT;
  v_receipt TEXT;
  v_tv_link_count INT;
  v_tv_status TEXT;
BEGIN
  SELECT count(*), count(DISTINCT id), coalesce(sum(amount), 0.00),
         coalesce(sum(CASE WHEN payment_method = 'Cash' THEN amount ELSE 0 END), 0.00),
         coalesce(sum(CASE WHEN payment_method = 'Transfer' THEN amount ELSE 0 END), 0.00)
  INTO v_pay_count, v_pay_uniq, v_pay_total, v_pay_cash, v_pay_transfer
  FROM public._audit_pre_deletion_financial_snapshot;

  IF v_pay_count <> 7 OR v_pay_uniq <> 7 OR v_pay_total <> 29000.00 THEN
    RAISE EXCEPTION 'FINANCIAL SNAPSHOT FAILED: Expected 7 unique payments totaling ₦29,000.00, captured % (unique %) totaling ₦%',
      v_pay_count, v_pay_uniq, v_pay_total;
  END IF;

  IF v_pay_cash <> 12750.00 OR v_pay_transfer <> 16250.00 THEN
    RAISE EXCEPTION 'FINANCIAL SNAPSHOT FAILED: Expected Cash ₦12,750.00 and Transfer ₦16,250.00, captured Cash ₦% and Transfer ₦%',
      v_pay_cash, v_pay_transfer;
  END IF;

  SELECT count(*), count(DISTINCT id), count(CASE WHEN status = 'verified' THEN 1 END)
  INTO v_tv_count, v_tv_uniq, v_tv_verified
  FROM public._audit_pre_deletion_transfer_snapshot;

  IF v_tv_count <> 4 OR v_tv_uniq <> 4 OR v_tv_verified <> 4 THEN
    RAISE EXCEPTION 'FINANCIAL SNAPSHOT FAILED: Expected 4 unique transfer verifications (all verified), captured % (unique %, verified %)',
      v_tv_count, v_tv_uniq, v_tv_verified;
  END IF;

  -- ---------------------------------------------------------------------------
  -- 4b. Exact Transfer-Verification Relationship Checks:
  -- Assert that each of the four transfer receipts (REC-202611-5110B, REC-202611-6085,
  -- REC-202611-4096, REC-202611-9220) has exactly one corresponding verification
  -- record linking to the payment with status = 'verified'.
  -- Strictly reject missing, duplicate, unexpected, or cash-linked verifications.
  -- ---------------------------------------------------------------------------
  FOREACH v_receipt IN ARRAY ARRAY['REC-202611-5110B', 'REC-202611-6085', 'REC-202611-4096', 'REC-202611-9220']
  LOOP
    SELECT count(*), coalesce(min(tv.status), 'missing')
    INTO v_tv_link_count, v_tv_status
    FROM public._audit_pre_deletion_transfer_snapshot tv
    JOIN public._audit_pre_deletion_financial_snapshot p ON tv.payment_id = p.id
    WHERE p.receipt_number = v_receipt;

    IF v_tv_link_count <> 1 THEN
      RAISE EXCEPTION 'TRANSFER VERIFICATION RELATIONSHIP FAILURE: Expected transfer receipt % to have exactly 1 verification record, found %',
        v_receipt, v_tv_link_count;
    END IF;

    IF v_tv_status <> 'verified' THEN
      RAISE EXCEPTION 'TRANSFER VERIFICATION RELATIONSHIP FAILURE: Expected transfer receipt % verification status to be ''verified'', found %',
        v_receipt, v_tv_status;
    END IF;
  END LOOP;

  -- Reject any transfer verification linking to a Cash payment
  SELECT count(*) INTO v_cash_tv_links
  FROM public._audit_pre_deletion_transfer_snapshot tv
  JOIN public._audit_pre_deletion_financial_snapshot p ON tv.payment_id = p.id
  WHERE p.payment_method = 'Cash';

  IF v_cash_tv_links > 0 THEN
    RAISE EXCEPTION 'TRANSFER VERIFICATION RELATIONSHIP FAILURE: Found % verification record(s) linked to Cash payments!',
      v_cash_tv_links;
  END IF;

  -- Reject duplicate transfer verifications (any payment having > 1 verification)
  SELECT count(*) INTO v_duplicate_tv_links
  FROM (
    SELECT payment_id, count(*) AS cnt
    FROM public._audit_pre_deletion_transfer_snapshot
    GROUP BY payment_id
    HAVING count(*) > 1
  ) d;

  IF v_duplicate_tv_links > 0 THEN
    RAISE EXCEPTION 'TRANSFER VERIFICATION RELATIONSHIP FAILURE: Found duplicate verification records for % payment(s)!',
      v_duplicate_tv_links;
  END IF;

  -- Reject unexpected transfer verifications (not matching the 4 expected transfer receipts)
  SELECT count(*) INTO v_unexpected_tvs
  FROM public._audit_pre_deletion_transfer_snapshot tv
  LEFT JOIN public._audit_pre_deletion_financial_snapshot p ON tv.payment_id = p.id
  WHERE p.id IS NULL OR p.receipt_number NOT IN ('REC-202611-5110B', 'REC-202611-6085', 'REC-202611-4096', 'REC-202611-9220');

  IF v_unexpected_tvs > 0 THEN
    RAISE EXCEPTION 'TRANSFER VERIFICATION RELATIONSHIP FAILURE: Found % unexpected verification record(s) not matching approved transfer receipts!',
      v_unexpected_tvs;
  END IF;

  SELECT count(*) INTO v_dc_count FROM public._audit_pre_deletion_closings_snapshot;
  SELECT count(DISTINCT id) INTO v_dc_uniq FROM public._audit_pre_deletion_closings_snapshot;
  IF v_dc_count <> 5 OR v_dc_uniq <> 5 THEN
    RAISE EXCEPTION 'FINANCIAL SNAPSHOT FAILED: Expected 5 unique daily closings, captured % (unique %)', v_dc_count, v_dc_uniq;
  END IF;

  RAISE NOTICE 'FINANCIAL SNAPSHOT CAPTURED & AUDITED: 7 payments (₦29,000.00: Cash ₦12,750.00, Transfer ₦16,250.00), 4 transfer verifications (all verified, 1-to-1 links, 0 cash links), 5 daily closings.';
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
    '_audit_pre_deletion_financial_snapshot',
    (SELECT count(*)::int FROM public._audit_pre_deletion_financial_snapshot),
    (
      SELECT encode(sha256(convert_to(
        coalesce(
          jsonb_agg(
            jsonb_build_array(
              id, receipt_number, visit_id, patient_id, amount, payment_method, 
              receiving_staff_id, receiving_staff_name, business_date, notes, 
              is_cancelled, cancelled_reason, cancelled_by, cancelled_at, created_at, 
              snapshot_status, closing_id
            ) ORDER BY id
          )::text,
          '[]'
        ),
        'UTF8'
      )), 'hex')
      FROM public._audit_pre_deletion_financial_snapshot
    ),
    ARRAY['id', 'receipt_number', 'visit_id', 'patient_id', 'amount', 'payment_method', 'receiving_staff_id', 'receiving_staff_name', 'business_date', 'notes', 'is_cancelled', 'cancelled_reason', 'cancelled_by', 'cancelled_at', 'created_at', 'snapshot_status', 'closing_id'],
    timezone('utc', now())
  ),
  (
    '_audit_pre_deletion_transfer_snapshot',
    (SELECT count(*)::int FROM public._audit_pre_deletion_transfer_snapshot),
    (
      SELECT encode(sha256(convert_to(
        coalesce(
          jsonb_agg(
            jsonb_build_array(
              id, payment_id, status, verified_by, verifier_name, verified_at, 
              bank_reference, notes, created_at, updated_at
            ) ORDER BY id
          )::text,
          '[]'
        ),
        'UTF8'
      )), 'hex')
      FROM public._audit_pre_deletion_transfer_snapshot
    ),
    ARRAY['id', 'payment_id', 'status', 'verified_by', 'verifier_name', 'verified_at', 'bank_reference', 'notes', 'created_at', 'updated_at'],
    timezone('utc', now())
  ),
  (
    '_audit_pre_deletion_closings_snapshot',
    (SELECT count(*)::int FROM public._audit_pre_deletion_closings_snapshot),
    (
      SELECT encode(sha256(convert_to(
        coalesce(
          jsonb_agg(
            jsonb_build_array(
              id, staff_id, staff_name, business_date, physical_cash_submitted, 
              transfer_amount_submitted, expected_cash, expected_transfer, 
              total_sales, total_received, difference, cash_discrepancy, 
              reconciliation_version, status, reviewed_by, reviewer_name, reviewed_at, 
              review_notes, submitted_at
            ) ORDER BY id
          )::text,
          '[]'
        ),
        'UTF8'
      )), 'hex')
      FROM public._audit_pre_deletion_closings_snapshot
    ),
    ARRAY['id', 'staff_id', 'staff_name', 'business_date', 'physical_cash_submitted', 'transfer_amount_submitted', 'expected_cash', 'expected_transfer', 'total_sales', 'total_received', 'difference', 'cash_discrepancy', 'reconciliation_version', 'status', 'reviewed_by', 'reviewer_name', 'reviewed_at', 'review_notes', 'submitted_at'],
    timezone('utc', now())
  );

-- -----------------------------------------------------------------------------
-- 6. Access Restriction & Row Level Security Lockdown
-- -----------------------------------------------------------------------------
ALTER TABLE public._audit_pre_deletion_financial_snapshot ENABLE ROW LEVEL SECURITY;
ALTER TABLE public._audit_pre_deletion_transfer_snapshot ENABLE ROW LEVEL SECURITY;
ALTER TABLE public._audit_pre_deletion_closings_snapshot ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public._audit_pre_deletion_financial_snapshot FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public._audit_pre_deletion_transfer_snapshot FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public._audit_pre_deletion_closings_snapshot FROM PUBLIC, anon, authenticated;

GRANT SELECT ON TABLE public._audit_pre_deletion_financial_snapshot TO service_role;
GRANT SELECT ON TABLE public._audit_pre_deletion_transfer_snapshot TO service_role;
GRANT SELECT ON TABLE public._audit_pre_deletion_closings_snapshot TO service_role;

COMMIT;
