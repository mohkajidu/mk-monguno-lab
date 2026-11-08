-- ==============================================================================
-- ROLLBACK: OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql
-- DESCRIPTION: Functional recovery rollback script with retained security improvements.
--              This is a functional rollback, NOT an exact database restoration:
--              1. Restores baseline single-closing RPC signatures and business logic.
--              2. Conditionally restores the unique staff/business-date constraint
--                 (unique_staff_closing_per_day) only if existing data permits.
--              3. Retains added schema columns (payments.snapshot_status,
--                 payments.closing_id, payments.cancelled_at, and
--                 closing_corrections.cascaded_to) as benign additions to avoid
--                 destructive table rewrites or data loss.
--              4. Retains safe function execution posture (restricted to authenticated
--                 staff and service_role) rather than restoring unsafe legacy anonymous
--                 (anon) execution grants.
--              5. Does NOT delete, truncate, or alter any payment records, visit records,
--                 or closing submissions created while Option A was active.
--              6. Safely drops triggers and internal schema without dangling dependencies.
-- TARGET:      Supabase PostgreSQL 17.11 (Project: xwgklvagvbszvhfnaayl)
-- STATUS:      Strictly Aligned to Verified Production Schema & Catalog State
-- DATE:        2026-11-05
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. DROP RESTRICTIVE STATE MACHINE TRIGGERS & FUNCTIONS
-- ------------------------------------------------------------------------------

DROP TRIGGER IF EXISTS trg_payments_protect_immutability ON public.payments;
DROP FUNCTION IF EXISTS public.fn_protect_payment_immutability();

DROP TRIGGER IF EXISTS trg_daily_closings_protect_immutability ON public.daily_closings;
DROP FUNCTION IF EXISTS public.fn_protect_closing_immutability();

-- ------------------------------------------------------------------------------
-- 2. DROP TRANSITION TABLE CONSTRAINTS ON PAYMENTS
-- ------------------------------------------------------------------------------

ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS chk_payment_snapshot_status_integrity;
ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS chk_payment_cancellation_integrity;

-- Drop non-destructive indexes created by migration
DROP INDEX IF EXISTS public.idx_payments_active_shift;
DROP INDEX IF EXISTS public.idx_payments_shift_reconciliation;
DROP INDEX IF EXISTS public.idx_closings_staff_date_submitted;

-- ------------------------------------------------------------------------------
-- 3. REMOVE NEW FUNCTION SIGNATURES CREATED BY MIGRATION
-- ------------------------------------------------------------------------------

-- Drop 10-parameter record_split_payment overload
DROP FUNCTION IF EXISTS public.record_split_payment(UUID, NUMERIC, NUMERIC, TEXT, TEXT, DATE, TEXT, TEXT, UUID, UUID);

-- Drop 5-parameter submit_daily_closing overload
DROP FUNCTION IF EXISTS public.submit_daily_closing(UUID, NUMERIC, DATE, NUMERIC, TEXT);

-- Drop 7-parameter record_lab_payment overload
DROP FUNCTION IF EXISTS public.record_lab_payment(UUID, NUMERIC, TEXT, TEXT, DATE, TEXT, TEXT);

-- ------------------------------------------------------------------------------
-- 4. RESTORE BASELINE RPCS (ZERO DEPENDENCY ON INTERNAL SCHEMA)
-- ------------------------------------------------------------------------------

-- 4.1 Restore baseline 8-param record_split_payment (from 20261107000000, OID 18132)
CREATE OR REPLACE FUNCTION public.record_split_payment(
    p_visit_id                uuid,
    p_cash_amount             numeric,
    p_transfer_amount         numeric,
    p_cash_receipt_number     text,
    p_transfer_receipt_number text,
    p_business_date           date default current_date,
    p_notes                   text default null,
    p_nonce                   text default null
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_staff_id            uuid;
    v_staff_name          text;
    v_patient_id          uuid;
    v_cash_payment_id     uuid;
    v_transfer_payment_id uuid;
    v_visit_status        text;
    v_total_amount        numeric;
    v_paid_amount         numeric;
    v_balance_amount      numeric;
    v_total_split         numeric;
BEGIN
    v_staff_id := public.current_staff_id();
    IF v_staff_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required: active staff profile not found.' USING ERRCODE = '42501';
    END IF;

    SELECT full_name INTO v_staff_name FROM public.staff_profiles WHERE id = v_staff_id;

    IF p_visit_id IS NULL THEN
        RAISE EXCEPTION 'Visit ID is required.' USING ERRCODE = '22023';
    END IF;

    IF p_cash_amount IS NULL OR p_cash_amount <= 0 THEN
        RAISE EXCEPTION 'Cash amount must be greater than zero in a split payment.' USING ERRCODE = '22023';
    END IF;

    IF p_transfer_amount IS NULL OR p_transfer_amount <= 0 THEN
        RAISE EXCEPTION 'Transfer amount must be greater than zero in a split payment.' USING ERRCODE = '22023';
    END IF;

    IF p_cash_receipt_number IS NULL OR trim(p_cash_receipt_number) = '' THEN
        RAISE EXCEPTION 'Cash receipt number is required.' USING ERRCODE = '22023';
    END IF;

    IF p_transfer_receipt_number IS NULL OR trim(p_transfer_receipt_number) = '' THEN
        RAISE EXCEPTION 'Transfer receipt number is required.' USING ERRCODE = '22023';
    END IF;

    IF p_cash_receipt_number = p_transfer_receipt_number THEN
        RAISE EXCEPTION 'Cash and Transfer receipt numbers must be distinct.' USING ERRCODE = '22023';
    END IF;

    IF p_business_date IS NULL THEN
        RAISE EXCEPTION 'Business date is required.' USING ERRCODE = '22023';
    END IF;

    PERFORM pg_advisory_xact_lock(hashtext('staff_shift_mutex:' || v_staff_id::text || ':' || p_business_date::text));

    SELECT patient_id, status, total_amount, paid_amount, balance_amount
    INTO v_patient_id, v_visit_status, v_total_amount, v_paid_amount, v_balance_amount
    FROM public.patient_visits
    WHERE id = p_visit_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Visit % not found.', p_visit_id USING ERRCODE = 'P0002';
    END IF;

    IF v_visit_status = 'cancelled' THEN
        RAISE EXCEPTION 'Cannot record payment for a cancelled visit.' USING ERRCODE = '22023';
    END IF;

    v_total_split := round((p_cash_amount + p_transfer_amount)::numeric, 2);
    IF v_total_split > v_balance_amount THEN
        RAISE EXCEPTION 'Total split payment (₦%) exceeds outstanding visit balance (₦%).',
            v_total_split, v_balance_amount USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.payments (
        receipt_number, visit_id, patient_id, amount, payment_method,
        receiving_staff_id, business_date, notes, receiving_staff_name
    ) VALUES (
        trim(p_cash_receipt_number), p_visit_id, v_patient_id, p_cash_amount, 'Cash',
        v_staff_id, p_business_date, p_notes, v_staff_name
    ) RETURNING id INTO v_cash_payment_id;

    INSERT INTO public.payments (
        receipt_number, visit_id, patient_id, amount, payment_method,
        receiving_staff_id, business_date, notes, receiving_staff_name
    ) VALUES (
        trim(p_transfer_receipt_number), p_visit_id, v_patient_id, p_transfer_amount, 'Transfer',
        v_staff_id, p_business_date, p_notes, v_staff_name
    ) RETURNING id INTO v_transfer_payment_id;

    INSERT INTO public.transfer_verifications (payment_id, status)
    VALUES (v_transfer_payment_id, 'pending');

    v_paid_amount    := round((v_paid_amount + v_total_split)::numeric, 2);
    v_balance_amount := round((v_total_amount - v_paid_amount)::numeric, 2);

    UPDATE public.patient_visits
    SET paid_amount    = v_paid_amount,
        balance_amount = v_balance_amount,
        status         = CASE WHEN v_balance_amount <= 0 THEN 'completed' ELSE status END
    WHERE id = p_visit_id;

    RETURN jsonb_build_object(
        'cash_payment_id',         v_cash_payment_id,
        'transfer_payment_id',     v_transfer_payment_id,
        'cash_receipt_number',     p_cash_receipt_number,
        'transfer_receipt_number', p_transfer_receipt_number,
        'total_amount',            v_total_split,
        'new_visit_balance',       v_balance_amount
    );
END;
$$;

-- 4.2 Restore baseline 4-param submit_daily_closing (from 20261110000000, OID 18188)
CREATE OR REPLACE FUNCTION public.submit_daily_closing(
    p_staff_id        uuid,
    p_physical_cash   numeric,
    p_business_date   date,
    p_actual_transfer numeric DEFAULT 0
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_caller_id          uuid;
    v_target_staff_id    uuid;
    v_expected_cash      numeric;
    v_expected_transfer  numeric;
    v_prior_cash         numeric;
    v_cumulative_cash    numeric;
    v_total_sales        numeric;
    v_total_received     numeric;
    v_difference         numeric;
    v_staff_name         text;
    v_closing_id         uuid;
BEGIN
    v_caller_id := public.current_staff_id();
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    v_target_staff_id := COALESCE(p_staff_id, v_caller_id);
    IF v_caller_id <> v_target_staff_id AND NOT public.is_superuser() THEN
        RAISE EXCEPTION 'Unauthorized: Cannot submit closing for another staff member.' USING ERRCODE = '42501';
    END IF;

    IF p_physical_cash IS NULL OR p_physical_cash < 0 THEN
        RAISE EXCEPTION 'Physical cash cannot be negative or null.' USING ERRCODE = '22023';
    END IF;

    PERFORM pg_advisory_xact_lock(hashtext('staff_shift_mutex:' || v_target_staff_id::text || ':' || p_business_date::text));

    SELECT COALESCE(SUM(amount), 0.00) INTO v_expected_cash
    FROM public.payments
    WHERE receiving_staff_id = v_target_staff_id
      AND business_date      = p_business_date
      AND lower(trim(payment_method)) = 'cash'
      AND is_cancelled       = false;

    SELECT COALESCE(SUM(amount), 0.00) INTO v_expected_transfer
    FROM public.payments
    WHERE receiving_staff_id = v_target_staff_id
      AND business_date      = p_business_date
      AND lower(trim(payment_method)) IN ('transfer', 'bank transfer', 'pos')
      AND is_cancelled       = false;

    SELECT COALESCE(SUM(physical_cash_submitted), 0.00) INTO v_prior_cash
    FROM public.daily_closings
    WHERE staff_id      = v_target_staff_id
      AND business_date = p_business_date;

    v_cumulative_cash := round((v_prior_cash + p_physical_cash)::numeric, 2);
    v_total_sales     := round((v_expected_cash + v_expected_transfer)::numeric, 2);
    v_total_received  := round((v_cumulative_cash + v_expected_transfer)::numeric, 2);
    v_difference      := round((v_total_received - v_total_sales)::numeric, 2);

    SELECT full_name INTO v_staff_name FROM public.staff_profiles WHERE id = v_target_staff_id;

    -- Option A: transfer totals are derived from actual payment records (v_expected_transfer)
    INSERT INTO public.daily_closings (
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
        submitted_at
    ) VALUES (
        v_target_staff_id,
        v_staff_name,
        p_business_date,
        p_physical_cash,
        v_expected_transfer,
        v_expected_cash,
        v_expected_transfer,
        v_total_sales,
        v_total_received,
        v_difference,
        round((v_cumulative_cash - v_expected_cash)::numeric, 2),
        2,
        'submitted',
        now()
    ) RETURNING id INTO v_closing_id;

    RETURN v_closing_id;
END;
$$;

-- 4.3 Restore baseline 6-param record_lab_payment (from 20261105000000, OID 18023)
CREATE OR REPLACE FUNCTION public.record_lab_payment(
    p_visit_id        uuid,
    p_amount          numeric,
    p_payment_method  text,
    p_receipt_number  text,
    p_business_date   date default current_date,
    p_notes           text default null
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_staff_id            uuid;
    v_staff_name          text;
    v_patient_id          uuid;
    v_payment_id          uuid;
    v_visit_status        text;
    v_total_amount        numeric;
    v_paid_amount         numeric;
    v_balance_amount      numeric;
BEGIN
    v_staff_id := public.current_staff_id();
    IF v_staff_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    SELECT full_name INTO v_staff_name FROM public.staff_profiles WHERE id = v_staff_id;

    IF p_visit_id IS NULL THEN
        RAISE EXCEPTION 'Visit ID is required.' USING ERRCODE = '22023';
    END IF;

    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'Payment amount must be greater than zero.' USING ERRCODE = '22023';
    END IF;

    IF p_payment_method IS NULL OR lower(trim(p_payment_method)) NOT IN ('cash', 'transfer', 'bank transfer') THEN
        RAISE EXCEPTION 'Invalid payment method: %, must be Cash or Transfer.' USING ERRCODE = '22023';
    END IF;

    IF p_receipt_number IS NULL OR trim(p_receipt_number) = '' THEN
        RAISE EXCEPTION 'Receipt number is required.' USING ERRCODE = '22023';
    END IF;

    IF p_business_date IS NULL THEN
        RAISE EXCEPTION 'Business date is required.' USING ERRCODE = '22023';
    END IF;

    PERFORM pg_advisory_xact_lock(hashtext('staff_shift_mutex:' || v_staff_id::text || ':' || p_business_date::text));

    SELECT patient_id, status, total_amount, paid_amount, balance_amount
    INTO v_patient_id, v_visit_status, v_total_amount, v_paid_amount, v_balance_amount
    FROM public.patient_visits
    WHERE id = p_visit_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Visit % not found.', p_visit_id USING ERRCODE = 'P0002';
    END IF;

    IF v_visit_status = 'cancelled' THEN
        RAISE EXCEPTION 'Cannot record payment for a cancelled visit.' USING ERRCODE = '22023';
    END IF;

    IF p_amount > v_balance_amount THEN
        RAISE EXCEPTION 'Payment amount (₦%) exceeds outstanding balance (₦%).', p_amount, v_balance_amount USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.payments (
        receipt_number, visit_id, patient_id, amount, payment_method,
        receiving_staff_id, business_date, notes, receiving_staff_name
    ) VALUES (
        trim(p_receipt_number), p_visit_id, v_patient_id, p_amount,
        CASE WHEN lower(trim(p_payment_method)) = 'cash' THEN 'Cash' ELSE 'Transfer' END,
        v_staff_id, p_business_date, p_notes, v_staff_name
    ) RETURNING id INTO v_payment_id;

    IF lower(trim(p_payment_method)) IN ('transfer', 'bank transfer') THEN
        INSERT INTO public.transfer_verifications (payment_id, status)
        VALUES (v_payment_id, 'pending');
    END IF;

    v_paid_amount    := round((v_paid_amount + p_amount)::numeric, 2);
    v_balance_amount := round((v_total_amount - v_paid_amount)::numeric, 2);

    UPDATE public.patient_visits
    SET paid_amount    = v_paid_amount,
        balance_amount = v_balance_amount,
        status         = CASE WHEN v_balance_amount <= 0 THEN 'completed' ELSE status END
    WHERE id = p_visit_id;

    RETURN v_payment_id;
END;
$$;

-- 4.4 Restore baseline cancel_lab_payment (from 20261105000000, OID 18025)
CREATE OR REPLACE FUNCTION public.cancel_lab_payment(
    p_payment_id uuid,
    p_reason     text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_staff_id       uuid;
    v_staff_name     text;
    v_visit_id       uuid;
    v_visit_status   text;
    v_total_amount   numeric;
    v_old_paid       numeric;
    v_new_paid       numeric;
    v_new_balance    numeric;
    v_amount         numeric;
    v_business_date  date;
    v_receiving_staff_id uuid;
BEGIN
    v_staff_id := public.current_staff_id();
    IF v_staff_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    IF NOT public.is_superuser() THEN
        RAISE EXCEPTION 'Unauthorized: Only superusers can cancel payments.' USING ERRCODE = '42501';
    END IF;

    IF p_payment_id IS NULL THEN
        RAISE EXCEPTION 'Payment ID is required.' USING ERRCODE = '22023';
    END IF;

    IF p_reason IS NULL OR trim(p_reason) = '' THEN
        RAISE EXCEPTION 'Cancellation reason is required.' USING ERRCODE = '22023';
    END IF;

    SELECT full_name INTO v_staff_name FROM public.staff_profiles WHERE id = v_staff_id;

    SELECT visit_id, receiving_staff_id, business_date, amount
    INTO v_visit_id, v_receiving_staff_id, v_business_date, v_amount
    FROM public.payments
    WHERE id = p_payment_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Payment % not found.', p_payment_id USING ERRCODE = 'P0002';
    END IF;

    PERFORM pg_advisory_xact_lock(hashtext('staff_shift_mutex:' || v_receiving_staff_id::text || ':' || v_business_date::text));

    SELECT status, total_amount, paid_amount
    INTO v_visit_status, v_total_amount, v_old_paid
    FROM public.patient_visits
    WHERE id = v_visit_id
    FOR UPDATE;

    UPDATE public.payments
    SET is_cancelled     = true,
        cancelled_reason = trim(p_reason),
        cancelled_by     = v_staff_id
    WHERE id = p_payment_id;

    v_new_paid    := round((v_old_paid - v_amount)::numeric, 2);
    v_new_balance := round((v_total_amount - v_new_paid)::numeric, 2);

    UPDATE public.patient_visits
    SET paid_amount    = v_new_paid,
        balance_amount = v_new_balance,
        status         = CASE WHEN v_new_balance > 0 AND status = 'completed' THEN 'pending' ELSE status END
    WHERE id = v_visit_id;
END;
$$;

-- 4.5 Restore baseline apply_closing_correction (from 20261105000000, OID 18121 - Aligned to Production Schema)
CREATE OR REPLACE FUNCTION public.apply_closing_correction(
    p_closing_id    uuid,
    p_new_cash      numeric,
    p_reason        text,
    p_authorized_by uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_authorizer_id   uuid;
    v_auth_name       text;
    v_target_closing  public.daily_closings%ROWTYPE;
    v_cash_diff       numeric;
    v_cascaded_ids    UUID[] := ARRAY[]::UUID[];
BEGIN
    v_authorizer_id := public.current_staff_id();
    IF v_authorizer_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    IF NOT public.is_superuser() THEN
        RAISE EXCEPTION 'Unauthorized: Only superusers can correct closings.' USING ERRCODE = '42501';
    END IF;

    IF p_closing_id IS NULL THEN
        RAISE EXCEPTION 'Closing ID is required.' USING ERRCODE = '22023';
    END IF;

    IF p_authorized_by <> v_authorizer_id THEN
        RAISE EXCEPTION 'authorized_by must match calling superuser.' USING ERRCODE = '22023';
    END IF;

    IF p_new_cash IS NULL OR p_new_cash < 0 THEN
        RAISE EXCEPTION 'New cash amount cannot be negative or null.' USING ERRCODE = '22023';
    END IF;

    IF p_reason IS NULL OR trim(p_reason) = '' THEN
        RAISE EXCEPTION 'Correction reason is required.' USING ERRCODE = '22023';
    END IF;

    SELECT full_name INTO v_auth_name FROM public.staff_profiles WHERE id = v_authorizer_id;

    -- Unlocked metadata probe
    SELECT * INTO v_target_closing
    FROM public.daily_closings
    WHERE id = p_closing_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Daily closing % not found.', p_closing_id USING ERRCODE = 'P0002';
    END IF;

    -- Level 1 Shift Mutex Acquisition before row locks
    PERFORM pg_advisory_xact_lock(
        hashtext('staff_shift_mutex:' || v_target_closing.staff_id::text || ':' || v_target_closing.business_date::text)
    );

    -- Level 5 Target Closing Row Lock
    SELECT * INTO v_target_closing
    FROM public.daily_closings
    WHERE id = p_closing_id
    FOR UPDATE;

    v_cash_diff := round((p_new_cash - v_target_closing.physical_cash_submitted)::numeric, 2);

    -- Identify and lock all subsequent closings for same cashier and date
    SELECT COALESCE(array_agg(id ORDER BY submitted_at ASC), ARRAY[]::UUID[])
    INTO v_cascaded_ids
    FROM (
        SELECT id
        FROM public.daily_closings
        WHERE staff_id = v_target_closing.staff_id
          AND business_date = v_target_closing.business_date
          AND submitted_at > v_target_closing.submitted_at
        ORDER BY submitted_at ASC
        FOR UPDATE
    ) sub;

    UPDATE public.daily_closings
    SET physical_cash_submitted = p_new_cash,
        total_received          = round((COALESCE(total_received, 0.00) + v_cash_diff)::numeric, 2),
        difference              = round((COALESCE(difference, 0.00) + v_cash_diff)::numeric, 2),
        cash_discrepancy        = round((COALESCE(cash_discrepancy, 0.00) + v_cash_diff)::numeric, 2),
        status                  = 'corrected',
        reviewed_by             = v_authorizer_id,
        reviewer_name           = v_auth_name,
        reviewed_at             = now(),
        review_notes            = COALESCE(review_notes || E'\n', '') || '[Correction Reason]: ' || trim(p_reason)
    WHERE id = p_closing_id;

    IF array_length(v_cascaded_ids, 1) > 0 THEN
        UPDATE public.daily_closings
        SET total_received   = round((COALESCE(total_received, 0.00) + v_cash_diff)::numeric, 2),
            difference       = round((COALESCE(difference, 0.00) + v_cash_diff)::numeric, 2),
            cash_discrepancy = round((COALESCE(cash_discrepancy, 0.00) + v_cash_diff)::numeric, 2),
            review_notes     = COALESCE(review_notes || E'\n', '') || 
                               '[Cascaded Correction from ' || p_closing_id::text || ']: cash_diff = ' || v_cash_diff::text
        WHERE id = ANY(v_cascaded_ids);
    END IF;

    INSERT INTO public.closing_corrections (
        closing_id,
        previous_cash_submitted,
        new_cash_submitted,
        reason,
        authorized_by,
        authorized_name,
        authorized_at,
        cascaded_to
    ) VALUES (
        p_closing_id,
        v_target_closing.physical_cash_submitted,
        p_new_cash,
        trim(p_reason),
        v_authorizer_id,
        v_auth_name,
        now(),
        v_cascaded_ids
    );
END;
$$;

-- 4.6 Restore baseline verify_daily_closing (from 20261105000000, OID 18190 - Aligned to Production Schema)
CREATE OR REPLACE FUNCTION public.verify_daily_closing(
    p_closing_id uuid,
    p_notes      text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_reviewer_id   uuid;
    v_reviewer_name text;
    v_closing       public.daily_closings%ROWTYPE;
BEGIN
    v_reviewer_id := public.current_staff_id();
    IF v_reviewer_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    IF p_closing_id IS NULL THEN
        RAISE EXCEPTION 'Closing ID is required.' USING ERRCODE = '22023';
    END IF;

    IF NOT public.is_superuser() THEN
        RAISE EXCEPTION 'Unauthorized: Only superusers can verify daily closings.' USING ERRCODE = '42501';
    END IF;

    -- Unlocked metadata probe
    SELECT * INTO v_closing
    FROM public.daily_closings
    WHERE id = p_closing_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Daily closing % not found.', p_closing_id USING ERRCODE = 'P0002';
    END IF;

    -- Level 1 Shift Mutex Acquisition before row lock
    PERFORM pg_advisory_xact_lock(
        hashtext('staff_shift_mutex:' || v_closing.staff_id::text || ':' || v_closing.business_date::text)
    );

    -- Level 5 Closing Row Lock
    SELECT * INTO v_closing
    FROM public.daily_closings
    WHERE id = p_closing_id
    FOR UPDATE;

    IF v_closing.status = 'approved' THEN
        RETURN;
    END IF;

    SELECT full_name INTO v_reviewer_name FROM public.staff_profiles WHERE id = v_reviewer_id;

    UPDATE public.daily_closings
    SET status        = 'approved',
        reviewed_by   = v_reviewer_id,
        reviewer_name = v_reviewer_name,
        reviewed_at   = now(),
        review_notes  = CASE 
                          WHEN p_notes IS NOT NULL AND trim(p_notes) <> '' 
                          THEN COALESCE(review_notes || E'\n', '') || '[Verification Note]: ' || trim(p_notes)
                          ELSE review_notes 
                        END
    WHERE id = p_closing_id;
END;
$$;

-- ------------------------------------------------------------------------------
-- 5. SAFELY REMOVE INTERNAL SCHEMA
-- ------------------------------------------------------------------------------

DROP TABLE IF EXISTS internal.closing_correction_authorizations;
DROP TABLE IF EXISTS internal.payment_requests;
DROP SCHEMA IF EXISTS internal CASCADE;

-- ------------------------------------------------------------------------------
-- 6. RESTORE ORIGINAL UNIQUE CONSTRAINT ON daily_closings (IF DATA PERMITS)
-- ------------------------------------------------------------------------------

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT staff_id, business_date 
    FROM public.daily_closings 
    GROUP BY staff_id, business_date 
    HAVING count(*) > 1
  ) THEN
    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint WHERE conname = 'unique_staff_closing_per_day'
    ) THEN
      ALTER TABLE public.daily_closings 
        ADD CONSTRAINT unique_staff_closing_per_day UNIQUE (staff_id, business_date);
    END IF;
  END IF;
END $$;

-- ------------------------------------------------------------------------------
-- 7. RESTORE FUNCTION PERMISSIONS & RLS POLICIES (PRODUCTION ALIGNED)
-- ------------------------------------------------------------------------------

-- 7.1 Function Permissions Restoration & Safe Rollback Limitation
-- ------------------------------------------------------------------------------
-- FORENSIC PREFLIGHT EVIDENCE (OPTION_A_PRODUCTION_PREFLIGHT_REPORT.md Section 4):
-- In baseline production prior to this migration, pg_proc recorded:
-- 1. record_lab_payment:       {postgres=X,anon=X,authenticated=X,service_role=X}
-- 2. cancel_lab_payment:       {postgres=X,anon=X,authenticated=X,service_role=X}
-- 3. apply_closing_correction: {postgres=X,anon=X,authenticated=X,service_role=X}
-- 4. record_split_payment:     {postgres=X,authenticated=X,service_role=X}
-- 5. submit_daily_closing:     {postgres=X,authenticated=X,service_role=X}
-- 6. verify_daily_closing:     {postgres=X,authenticated=X,service_role=X}
--
-- SAFE ROLLBACK SECURITY POSTURE:
-- A literal restoration of baseline permissions would re-grant EXECUTE on
-- record_lab_payment, cancel_lab_payment, and apply_closing_correction to 'anon'.
-- Leaving unauthenticated execute privileges open on financial RPCs was an unintended
-- legacy vulnerability in early schema migrations.
-- Therefore, this rollback script by default enforces SAFE RESTORATION:
--   - Functions are restored to their pre-migration baseline parameter signatures.
--   - EXECUTE is granted to authenticated staff and service_role.
--   - EXECUTE for anon and PUBLIC remains revoked.
--
-- If literal insecure pre-migration grants (including anon) are strictly mandated,
-- the following statements may be uncommented:
-- GRANT EXECUTE ON FUNCTION public.record_lab_payment(uuid, numeric, text, text, date, text) TO anon;
-- GRANT EXECUTE ON FUNCTION public.cancel_lab_payment(uuid, text) TO anon;
-- GRANT EXECUTE ON FUNCTION public.apply_closing_correction(uuid, numeric, text, uuid) TO anon;

REVOKE ALL ON FUNCTION public.record_split_payment(uuid, numeric, numeric, text, text, date, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.record_lab_payment(uuid, numeric, text, text, date, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.cancel_lab_payment(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.apply_closing_correction(uuid, numeric, text, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.verify_daily_closing(uuid, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.record_split_payment(uuid, numeric, numeric, text, text, date, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_lab_payment(uuid, numeric, text, text, date, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_lab_payment(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.apply_closing_correction(uuid, numeric, text, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.verify_daily_closing(uuid, text) TO authenticated, service_role;

-- 7.2 RLS Policies for payments table
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "payments: own or superuser reads" ON public.payments;
DROP POLICY IF EXISTS "payments: superuser inserts directly" ON public.payments;
DROP POLICY IF EXISTS "payments: no direct update" ON public.payments;
DROP POLICY IF EXISTS "payments: no api delete" ON public.payments;

CREATE POLICY "payments: own or superuser reads"
  ON public.payments FOR SELECT TO authenticated
  USING (receiving_staff_id = current_staff_id() OR is_superuser());

CREATE POLICY "payments: superuser inserts directly"
  ON public.payments FOR INSERT TO authenticated
  WITH CHECK (is_superuser());

CREATE POLICY "payments: no direct update"
  ON public.payments FOR UPDATE TO authenticated
  USING (false);

CREATE POLICY "payments: no api delete"
  ON public.payments FOR DELETE TO authenticated
  USING (false);

-- 7.3 RLS Policies for daily_closings table
ALTER TABLE public.daily_closings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "daily_closings: own or superuser reads" ON public.daily_closings;
DROP POLICY IF EXISTS "daily_closings: staff submits own" ON public.daily_closings;
DROP POLICY IF EXISTS "daily_closings: superuser updates" ON public.daily_closings;
DROP POLICY IF EXISTS "daily_closings: no api delete" ON public.daily_closings;

CREATE POLICY "daily_closings: own or superuser reads"
  ON public.daily_closings FOR SELECT TO authenticated
  USING (staff_id = current_staff_id() OR is_superuser());

CREATE POLICY "daily_closings: staff submits own"
  ON public.daily_closings FOR INSERT TO authenticated
  WITH CHECK (staff_id = current_staff_id() AND status = 'submitted');

CREATE POLICY "daily_closings: superuser updates"
  ON public.daily_closings FOR UPDATE TO authenticated
  USING (is_superuser());

CREATE POLICY "daily_closings: no api delete"
  ON public.daily_closings FOR DELETE TO authenticated
  USING (false);

-- 7.4 RLS Policies for closing_corrections table (Aligned with Production Columns)
ALTER TABLE public.closing_corrections ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "closing_corrections: superuser reads" ON public.closing_corrections;
DROP POLICY IF EXISTS "closing_corrections: superuser inserts own" ON public.closing_corrections;
DROP POLICY IF EXISTS "closing_corrections: no update" ON public.closing_corrections;
DROP POLICY IF EXISTS "closing_corrections: no delete" ON public.closing_corrections;

CREATE POLICY "closing_corrections: superuser reads"
  ON public.closing_corrections FOR SELECT TO authenticated
  USING (is_superuser());

CREATE POLICY "closing_corrections: superuser inserts own"
  ON public.closing_corrections FOR INSERT TO authenticated
  WITH CHECK (is_superuser() AND authorized_by = current_staff_id());

CREATE POLICY "closing_corrections: no update"
  ON public.closing_corrections FOR UPDATE TO authenticated
  USING (false);

CREATE POLICY "closing_corrections: no delete"
  ON public.closing_corrections FOR DELETE TO authenticated
  USING (false);

COMMIT;

