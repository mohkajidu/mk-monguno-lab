-- =============================================================================
-- Script: scripts/pre_deletion_preview.sql
-- Description:
--   READ-ONLY preview query that enumerates every exact record that would be
--   affected, detailing foreign keys, payments, daily closings, and discrepancies.
--   NEVER MUTATES ANY DATA.
--
-- AUTHORITATIVE PATIENT IDENTITY SCOPE:
--   - Exactly TWO legacy training patients exist in public.patients:
--     1. 8f419b26-b6cc-489f-b393-5fd8dd365682 (LAB-2026-1001: Doctor Isa)
--     2. 8dcdbadf-177e-46d6-b630-15b7a936d152 (LAB-2026-1002: Mohammed Bukar Kajidu)
--   - No other patient records exist or will be affected.
--   - Historical fictitious UUIDs (5415a9fb... and 6f60dd24...) were phantom placeholders
--     from prior draft iterations and are strictly excluded from deletion scope.
-- =============================================================================

WITH target_patients AS (
  SELECT 
    id, 
    patient_number, 
    full_name, 
    gender, 
    age_category, 
    phone, 
    created_at
  FROM public.patients
  WHERE id IN (
    '8f419b26-b6cc-489f-b393-5fd8dd365682'::uuid,
    '8dcdbadf-177e-46d6-b630-15b7a936d152'::uuid
  )
  OR patient_number IN ('LAB-2026-1001', 'LAB-2026-1002')
),
target_visits AS (
  SELECT 
    pv.id, 
    pv.visit_number, 
    pv.patient_id, 
    tp.patient_number,
    pv.total_amount, 
    pv.paid_amount, 
    pv.balance_amount,
    pv.status,
    pv.created_at
  FROM public.patient_visits pv
  JOIN target_patients tp ON pv.patient_id = tp.id
),
target_ordered_tests AS (
  SELECT 
    ot.id, 
    ot.visit_id, 
    ot.test_code, 
    ot.test_name, 
    ot.price_snapshot, 
    ot.status
  FROM public.ordered_tests ot
  JOIN target_visits tv ON ot.visit_id = tv.id
),
target_results AS (
  SELECT 
    tr.id, 
    tr.ordered_test_id, 
    tr.visit_id, 
    tr.patient_id, 
    tr.status, 
    tr.released_at, 
    tr.reviewed_by
  FROM public.test_results tr
  JOIN target_patients tp ON tr.patient_id = tp.id
),
target_payments AS (
  SELECT 
    p.id, 
    p.receipt_number, 
    p.visit_id, 
    p.patient_id, 
    p.amount, 
    p.payment_method, 
    p.snapshot_status,
    p.closing_id,
    p.business_date,
    p.created_at
  FROM public.payments p
  JOIN target_patients tp ON p.patient_id = tp.id
),
target_transfer_verifications AS (
  SELECT 
    tv.id, 
    tv.payment_id, 
    tv.status, 
    tv.verified_by, 
    tv.verifier_name, 
    tv.bank_reference
  FROM public.transfer_verifications tv
  JOIN target_payments tp ON tv.payment_id = tp.id
),
target_closings AS (
  SELECT 
    dc.id, 
    dc.business_date, 
    dc.staff_id,
    dc.physical_cash_submitted, 
    dc.expected_cash, 
    dc.cash_discrepancy,
    dc.status,
    dc.submitted_at
  FROM public.daily_closings dc
)
SELECT '1. TARGET PATIENTS' AS record_type, count(*) AS total_count, jsonb_agg(to_jsonb(t)) AS details FROM target_patients t
UNION ALL
SELECT '2. TARGET VISITS', count(*), jsonb_agg(to_jsonb(t)) FROM target_visits t
UNION ALL
SELECT '3. TARGET ORDERED TESTS', count(*), jsonb_agg(to_jsonb(t)) FROM target_ordered_tests t
UNION ALL
SELECT '4. TARGET TEST RESULTS', count(*), jsonb_agg(to_jsonb(t)) FROM target_results t
UNION ALL
SELECT '5. TARGET PAYMENTS', count(*), jsonb_agg(to_jsonb(t)) FROM target_payments t
UNION ALL
SELECT '6. TARGET TRANSFER VERIFICATIONS', count(*), jsonb_agg(to_jsonb(t)) FROM target_transfer_verifications t
UNION ALL
SELECT '7. TARGET DAILY CLOSINGS (MUST BE PROTECTED)', count(*), jsonb_agg(to_jsonb(t)) FROM target_closings t;
