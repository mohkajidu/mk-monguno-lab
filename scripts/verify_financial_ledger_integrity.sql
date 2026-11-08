-- =============================================================================
-- Script: scripts/verify_financial_ledger_integrity.sql
-- Description:
--   Post-deletion audit verification query that compares the live database state
--   against the immutable pre-deletion snapshot tables.
--   Performs exhaustive field-by-field comparisons across payments (7 records, ₦29,000),
--   transfer verifications (4 records, all verified), and daily closings (5 records),
--   including all Option A reconciliation fields. Asserts exact discrepancy preservation,
--   closing linkage, and confirms zero PII leakage against actual legacy patient identifiers.
-- =============================================================================

DO $$
DECLARE
  v_snap_payment_count INT;
  v_live_payment_count INT;
  v_missing_payments INT;
  v_unexpected_payments INT;
  v_duplicate_payments INT;
  v_corrupted_payment_fields INT;
  v_non_null_patients INT;
  v_non_null_visits INT;
  v_pay_total NUMERIC(14,2);
  v_pay_cash NUMERIC(14,2);
  v_pay_transfer NUMERIC(14,2);
  v_pii_in_notes INT;
  v_invalid_closing_refs INT;
  v_snap_transfer_count INT;
  v_live_transfer_count INT;
  v_missing_transfers INT;
  v_unexpected_transfers INT;
  v_duplicate_transfers INT;
  v_cash_transfer_links INT;
  v_corrupted_transfer_fields INT;
  v_unverified_transfers INT;
  v_receipt TEXT;
  v_tv_link_count INT;
  v_tv_status TEXT;
  v_snap_closing_count INT;
  v_live_closing_count INT;
  v_missing_closings INT;
  v_unexpected_closings INT;
  v_duplicate_closings INT;
  v_corrupted_closing_fields INT;
  v_rec_closing UUID;
  v_disc_20261102 NUMERIC(14,2);
  v_disc_20261030 NUMERIC(14,2);
BEGIN
  -- ---------------------------------------------------------------------------
  -- 1. VERIFY ALL 7 PAYMENTS (ROW COUNTS, MISSING, UNEXPECTED, TOTALS, PARITY)
  -- ---------------------------------------------------------------------------
  SELECT count(*) INTO v_snap_payment_count FROM public._audit_pre_deletion_financial_snapshot;
  SELECT count(*) INTO v_live_payment_count FROM public.payments;

  IF v_snap_payment_count <> 7 OR v_live_payment_count <> 7 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Payment row count mismatch! Snapshot has % (expected 7), Live has % (expected 7)',
      v_snap_payment_count, v_live_payment_count;
  END IF;

  SELECT 
    coalesce(sum(amount), 0.00),
    coalesce(sum(CASE WHEN payment_method = 'Cash' THEN amount ELSE 0 END), 0.00),
    coalesce(sum(CASE WHEN payment_method = 'Transfer' THEN amount ELSE 0 END), 0.00)
  INTO v_pay_total, v_pay_cash, v_pay_transfer
  FROM public.payments;

  IF v_pay_total <> 29000.00 OR v_pay_cash <> 12750.00 OR v_pay_transfer <> 16250.00 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Payment totals mismatch! Expected Total ₦29,000.00 (Cash ₦12,750.00, Transfer ₦16,250.00), found Total ₦% (Cash ₦%, Transfer ₦%)',
      v_pay_total, v_pay_cash, v_pay_transfer;
  END IF;

  SELECT count(*) INTO v_missing_payments
  FROM public._audit_pre_deletion_financial_snapshot snap
  LEFT JOIN public.payments live ON snap.id = live.id
  WHERE live.id IS NULL;

  IF v_missing_payments > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: % payments from snapshot are missing in live database!', v_missing_payments;
  END IF;

  SELECT count(*) INTO v_unexpected_payments
  FROM public.payments live
  LEFT JOIN public._audit_pre_deletion_financial_snapshot snap ON live.id = snap.id
  WHERE snap.id IS NULL;

  IF v_unexpected_payments > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % unexpected payments in live database not present in snapshot!', v_unexpected_payments;
  END IF;

  -- Duplicate Payment ID Guard
  SELECT count(*) - count(DISTINCT id) INTO v_duplicate_payments FROM public.payments;
  IF v_duplicate_payments > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % duplicate payment ID(s) in live database!', v_duplicate_payments;
  END IF;

  -- Valid Closing Reference Guard: any payment with closing_id must reference a valid daily closing
  SELECT count(*) INTO v_invalid_closing_refs
  FROM public.payments p
  LEFT JOIN public.daily_closings dc ON p.closing_id = dc.id
  WHERE p.closing_id IS NOT NULL AND dc.id IS NULL;

  IF v_invalid_closing_refs > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % payment(s) with invalid or non-existent closing_id references!', v_invalid_closing_refs;
  END IF;

  -- Exhaustive field-by-field comparison for all unchanged payment fields (including authentic notes)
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
    RAISE EXCEPTION 'AUDIT VIOLATION: % payments have corrupted fields compared to pre-deletion snapshot!', v_corrupted_payment_fields;
  END IF;

  -- Intentional change verification: patient_id and visit_id MUST BE NULL
  SELECT count(*) INTO v_non_null_patients FROM public.payments WHERE patient_id IS NOT NULL;
  IF v_non_null_patients > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % payments where patient_id was not decoupled to NULL!', v_non_null_patients;
  END IF;

  SELECT count(*) INTO v_non_null_visits FROM public.payments WHERE visit_id IS NOT NULL;
  IF v_non_null_visits > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % payments where visit_id was not decoupled to NULL!', v_non_null_visits;
  END IF;

  -- Assert authentic split payment notes are preserved
  IF NOT EXISTS (
    SELECT 1 FROM public.payments 
    WHERE receipt_number = 'REC-202611-5110A' 
      AND notes = 'Split Payment — Cash portion'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.payments 
    WHERE receipt_number = 'REC-202611-5110B' 
      AND notes = 'Split Payment — Transfer portion'
  ) THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Authentic split payment notes were unexpectedly altered!';
  END IF;

  -- Zero PII Leakage Check: verify payment notes contain no actual legacy patient names, numbers, or phones
  SELECT count(*) INTO v_pii_in_notes 
  FROM public.payments
  WHERE notes ~* '(Doctor Isa|Isa|Mohammed Bukar Kajidu|Bukar Kajidu|LAB-2026-1001|LAB-2026-1002|08031234567|08039876543)';

  IF v_pii_in_notes > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % payment(s) retaining actual legacy patient PII in notes!', v_pii_in_notes;
  END IF;

  -- ---------------------------------------------------------------------------
  -- 2. VERIFY ALL 4 TRANSFER VERIFICATIONS (ALL 10 FIELDS INCLUDING NOTES & UPDATED_AT)
  -- ---------------------------------------------------------------------------
  SELECT count(*) INTO v_snap_transfer_count FROM public._audit_pre_deletion_transfer_snapshot;
  SELECT count(*) INTO v_live_transfer_count FROM public.transfer_verifications;

  IF v_snap_transfer_count <> 4 OR v_live_transfer_count <> 4 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Transfer verification row count mismatch! Snapshot has % (expected 4), Live has % (expected 4)',
      v_snap_transfer_count, v_live_transfer_count;
  END IF;

  SELECT count(*) INTO v_unverified_transfers 
  FROM public.transfer_verifications 
  WHERE status <> 'verified';

  IF v_unverified_transfers > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % transfer verification(s) that are not in verified status!', v_unverified_transfers;
  END IF;

  SELECT count(*) INTO v_missing_transfers
  FROM public._audit_pre_deletion_transfer_snapshot snap
  LEFT JOIN public.transfer_verifications live ON snap.id = live.id
  WHERE live.id IS NULL;

  IF v_missing_transfers > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: % transfer verifications missing in live database!', v_missing_transfers;
  END IF;

  SELECT count(*) INTO v_unexpected_transfers
  FROM public.transfer_verifications live
  LEFT JOIN public._audit_pre_deletion_transfer_snapshot snap ON live.id = snap.id
  WHERE snap.id IS NULL;

  IF v_unexpected_transfers > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % unexpected transfer verifications in live database!', v_unexpected_transfers;
  END IF;

  -- Duplicate Transfer Verification ID Guard
  SELECT count(*) - count(DISTINCT id) INTO v_duplicate_transfers FROM public.transfer_verifications;
  IF v_duplicate_transfers > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % duplicate transfer verification ID(s) in live database!', v_duplicate_transfers;
  END IF;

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
    RAISE EXCEPTION 'AUDIT VIOLATION: % transfer verifications have corrupted fields!', v_corrupted_transfer_fields;
  END IF;

  -- Exact 1-to-1 Transfer Linkage & Cash Segregation Checks
  FOREACH v_receipt IN ARRAY ARRAY['REC-202611-5110B', 'REC-202611-6085', 'REC-202611-4096', 'REC-202611-9220']
  LOOP
    SELECT count(*), coalesce(min(tv.status), 'missing')
    INTO v_tv_link_count, v_tv_status
    FROM public.transfer_verifications tv
    JOIN public.payments p ON tv.payment_id = p.id
    WHERE p.receipt_number = v_receipt;

    IF v_tv_link_count <> 1 THEN
      RAISE EXCEPTION 'AUDIT VIOLATION: Transfer receipt % does not have exactly 1 verification record! Found: %',
        v_receipt, v_tv_link_count;
    END IF;

    IF v_tv_status <> 'verified' THEN
      RAISE EXCEPTION 'AUDIT VIOLATION: Transfer receipt % verification status is % (expected ''verified'')!',
        v_receipt, v_tv_status;
    END IF;
  END LOOP;

  -- Reject any transfer verification linking to a Cash payment
  SELECT count(*) INTO v_cash_transfer_links
  FROM public.transfer_verifications tv
  JOIN public.payments p ON tv.payment_id = p.id
  WHERE p.payment_method = 'Cash';

  IF v_cash_transfer_links > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % transfer verification(s) linked to Cash payments!', v_cash_transfer_links;
  END IF;

  -- ---------------------------------------------------------------------------
  -- 3. EXHAUSTIVE DAILY CLOSING VERIFICATION (ALL 5 CLOSINGS, ALL 19 RECONCILIATION FIELDS)
  -- ---------------------------------------------------------------------------
  SELECT count(*) INTO v_snap_closing_count FROM public._audit_pre_deletion_closings_snapshot;
  SELECT count(*) INTO v_live_closing_count FROM public.daily_closings;

  IF v_snap_closing_count <> 5 OR v_live_closing_count <> 5 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Daily closing row count mismatch! Snapshot has % (expected 5), Live has % (expected 5)',
      v_snap_closing_count, v_live_closing_count;
  END IF;

  -- Duplicate Daily Closing ID Guard
  SELECT count(*) - count(DISTINCT id) INTO v_duplicate_closings FROM public.daily_closings;
  IF v_duplicate_closings > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % duplicate daily closing ID(s) in live database!', v_duplicate_closings;
  END IF;

  SELECT count(*) INTO v_missing_closings
  FROM public._audit_pre_deletion_closings_snapshot snap
  LEFT JOIN public.daily_closings live ON snap.id = live.id
  WHERE live.id IS NULL;

  IF v_missing_closings > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: % daily closings missing in live database!', v_missing_closings;
  END IF;

  SELECT count(*) INTO v_unexpected_closings
  FROM public.daily_closings live
  LEFT JOIN public._audit_pre_deletion_closings_snapshot snap ON live.id = snap.id
  WHERE snap.id IS NULL;

  IF v_unexpected_closings > 0 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Found % unexpected daily closings in live database!', v_unexpected_closings;
  END IF;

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
    RAISE EXCEPTION 'AUDIT VIOLATION: % daily closings have altered reconciliation fields!', v_corrupted_closing_fields;
  END IF;

  -- ---------------------------------------------------------------------------
  -- 4. SPECIFIC DISCREPANCY & RECEIPT-CLOSING LINK VERIFICATION
  -- ---------------------------------------------------------------------------
  -- Verify REC-202611-9119 remains linked to 2026-11-02 closing (15413c27...)
  SELECT closing_id INTO v_rec_closing
  FROM public.payments
  WHERE receipt_number = 'REC-202611-9119';

  IF v_rec_closing IS DISTINCT FROM '15413c27-d75c-444a-a2f8-3fde34224ed1'::uuid THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Payment REC-202611-9119 lost its link to closing 15413c27-d75c-444a-a2f8-3fde34224ed1! Found: %', v_rec_closing;
  END IF;

  -- Verify closing 15413c27 retains exact -₦8,500.00 discrepancy
  SELECT cash_discrepancy INTO v_disc_20261102
  FROM public.daily_closings
  WHERE id = '15413c27-d75c-444a-a2f8-3fde34224ed1'::uuid;

  IF v_disc_20261102 <> -8500.00 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Closing 15413c27 discrepancy corrupted! Expected -8500.00, found %', v_disc_20261102;
  END IF;

  -- Verify closing cca82ba7 retains exact +₦10,000.00 discrepancy
  SELECT cash_discrepancy INTO v_disc_20261030
  FROM public.daily_closings
  WHERE id = 'cca82ba7-a20d-4008-8b96-5f85232ae25f'::uuid;

  IF v_disc_20261030 <> 10000.00 THEN
    RAISE EXCEPTION 'AUDIT VIOLATION: Closing cca82ba7 discrepancy corrupted! Expected +10000.00, found %', v_disc_20261030;
  END IF;

  RAISE NOTICE '================================================================';
  RAISE NOTICE 'FINANCIAL LEDGER COMPREHENSIVE AUDIT PASSED (100%%):';
  RAISE NOTICE '- All 7 payments verified across 14 unchanged fields (₦29,000.00: Cash ₦12,750.00, Transfer ₦16,250.00).';
  RAISE NOTICE '- Intentional decoupling verified: patient_id and visit_id are NULL.';
  RAISE NOTICE '- Authentic payment notes verified: zero PII of legacy patients.';
  RAISE NOTICE '- All 4 transfer verifications verified across all 10 fields (all verified).';
  RAISE NOTICE '- All 5 daily closings verified across all 18 reconciliation fields.';
  RAISE NOTICE '- Historical discrepancies (-₦8,500, +₦10,000, and all closing discrepancies) preserved exactly.';
  RAISE NOTICE '- REC-202611-9119 link to closing 15413c27 preserved.';
  RAISE NOTICE '================================================================';
END;
$$;
