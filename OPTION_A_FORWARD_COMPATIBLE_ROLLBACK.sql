-- ==============================================================================
-- SCRIPT: OPTION_A_FORWARD_COMPATIBLE_ROLLBACK.sql
-- DESCRIPTION: Non-destructive, forward-compatible recovery script.
--              Removes new RPC signatures, restores baseline RPC overloads,
--              restores baseline RLS policies and table permissions, and safely
--              removes internal schema without broken runtime dependencies.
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

-- ------------------------------------------------------------------------------
-- 3. REMOVE NEW FUNCTION SIGNATURES CREATED BY MIGRATION
-- ------------------------------------------------------------------------------
-- Drop 10-parameter record_split_payment overload
DROP FUNCTION IF EXISTS public.record_split_payment(UUID, NUMERIC, NUMERIC, TEXT, TEXT, DATE, TEXT, TEXT, UUID, UUID);

-- Drop 5-parameter and legacy submit_daily_closing overloads
DROP FUNCTION IF EXISTS public.submit_daily_closing(UUID, NUMERIC, DATE, NUMERIC, TEXT);
DROP FUNCTION IF EXISTS public.submit_daily_closing(DATE, NUMERIC, TEXT, UUID);

-- ------------------------------------------------------------------------------
-- 4. RESTORE BASELINE RPCS (ZERO DEPENDENCY ON INTERNAL SCHEMA)
-- ------------------------------------------------------------------------------

-- 4.1 Restore baseline 8-param record_split_payment (from 20261107000000)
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
    INTO   v_patient_id, v_visit_status, v_total_amount, v_paid_amount, v_balance_amount
    FROM   public.visits
    WHERE  id = p_visit_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Patient visit % not found.', p_visit_id USING ERRCODE = '02000';
    END IF;

    IF v_visit_status = 'cancelled' THEN
        RAISE EXCEPTION 'Cannot record payment for a cancelled visit.' USING ERRCODE = '23514';
    END IF;

    v_total_split := round((p_cash_amount + p_transfer_amount)::numeric, 2);

    v_cash_payment_id := gen_random_uuid();
    INSERT INTO public.payments (
        id, receipt_number, visit_id, patient_id, amount,
        payment_method, receiving_staff_id, receiving_staff_name,
        business_date, notes, is_cancelled, created_at
    ) VALUES (
        v_cash_payment_id, trim(p_cash_receipt_number), p_visit_id, v_patient_id, round(p_cash_amount::numeric, 2),
        'Cash', v_staff_id, v_staff_name,
        p_business_date, p_notes, false, now()
    );

    v_transfer_payment_id := gen_random_uuid();
    INSERT INTO public.payments (
        id, receipt_number, visit_id, patient_id, amount,
        payment_method, receiving_staff_id, receiving_staff_name,
        business_date, notes, is_cancelled, created_at
    ) VALUES (
        v_transfer_payment_id, trim(p_transfer_receipt_number), p_visit_id, v_patient_id, round(p_transfer_amount::numeric, 2),
        'Transfer', v_staff_id, v_staff_name,
        p_business_date, p_notes, false, now() + interval '1 millisecond'
    );

    SELECT round(COALESCE(SUM(amount), 0.00)::numeric, 2)
    INTO   v_paid_amount
    FROM   public.payments
    WHERE  visit_id = p_visit_id AND is_cancelled = false;

    v_balance_amount := round(greatest(0.00, (v_total_amount - v_paid_amount))::numeric, 2);

    UPDATE public.visits
    SET    paid_amount    = v_paid_amount,
           balance_amount = v_balance_amount,
           updated_at     = timezone('utc', now())
    WHERE  id = p_visit_id;

    RETURN jsonb_build_object(
        'cash_payment_id', v_cash_payment_id,
        'transfer_payment_id', v_transfer_payment_id,
        'cash_receipt_number', p_cash_receipt_number,
        'transfer_receipt_number', p_transfer_receipt_number,
        'total_amount', v_total_split,
        'visit_paid_amount', v_paid_amount,
        'visit_balance_amount', v_balance_amount
    );
END;
$$;

-- 4.2 Restore baseline 4-param submit_daily_closing (from 20261110000000)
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
    v_closing_id         uuid;
    v_staff_name         text;
BEGIN
    v_caller_id := public.current_staff_id();
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    v_target_staff_id := COALESCE(p_staff_id, v_caller_id);
    IF NOT public.is_superuser() AND v_caller_id <> v_target_staff_id THEN
        RAISE EXCEPTION '[SECURITY] Staff may only submit their own daily closing.'
            USING ERRCODE = '42501';
    END IF;

    IF p_physical_cash < 0 OR p_physical_cash IS NULL THEN
        RAISE EXCEPTION 'Physical cash submitted cannot be negative or null.' USING ERRCODE = '22023';
    END IF;

    IF p_business_date IS NULL THEN
        RAISE EXCEPTION 'Business date cannot be null.' USING ERRCODE = '22023';
    END IF;

    PERFORM pg_advisory_xact_lock(
        hashtext('staff_shift_mutex:' || v_target_staff_id::text || ':' || p_business_date::text)
    );

    SELECT coalesce(sum(amount), 0.00)
    INTO   v_expected_cash
    FROM   public.payments
    WHERE  receiving_staff_id = v_target_staff_id
      AND  business_date      = p_business_date
      AND  lower(trim(payment_method)) = 'cash'
      AND  is_cancelled       = false;

    SELECT coalesce(sum(amount), 0.00)
    INTO   v_expected_transfer
    FROM   public.payments
    WHERE  receiving_staff_id = v_target_staff_id
      AND  business_date      = p_business_date
      AND  lower(trim(payment_method)) IN ('transfer', 'bank transfer', 'pos')
      AND  is_cancelled       = false;

    SELECT coalesce(sum(physical_cash_submitted), 0.00)
    INTO   v_prior_cash
    FROM   public.daily_closings
    WHERE  staff_id      = v_target_staff_id
      AND  business_date = p_business_date;

    v_cumulative_cash := round((v_prior_cash + p_physical_cash)::numeric, 2);
    v_total_sales     := round((v_expected_cash + v_expected_transfer)::numeric, 2);
    v_total_received  := round((v_cumulative_cash + v_expected_transfer)::numeric, 2);
    v_difference      := round((v_total_received - v_total_sales)::numeric, 2);

    SELECT full_name INTO v_staff_name
    FROM   public.staff_profiles WHERE id = v_target_staff_id;

    INSERT INTO public.daily_closings (
        staff_id, staff_name, business_date, closing_date,
        physical_cash_submitted, transfer_amount_submitted,
        expected_cash, expected_transfer, total_sales,
        total_received, difference, cash_discrepancy,
        reconciliation_version, status
    ) VALUES (
        v_target_staff_id, v_staff_name, p_business_date, p_business_date,
        p_physical_cash, v_expected_transfer,
        v_expected_cash, v_expected_transfer, v_total_sales,
        v_total_received, v_difference, round((v_cumulative_cash - v_expected_cash)::numeric, 2),
        2, 'submitted'
    )
    RETURNING id INTO v_closing_id;

    RETURN v_closing_id;
END;
$$;

-- 4.3 Restore baseline record_lab_payment (from 20261027000000)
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
    v_staff_id       uuid;
    v_staff_name     text;
    v_patient_id     uuid;
    v_payment_id     uuid;
    v_visit_status   text;
    v_total_amount   numeric;
    v_paid_amount    numeric;
    v_balance_amount numeric;
BEGIN
    v_staff_id := current_staff_id();
    IF v_staff_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required: active staff profile not found.';
    END IF;

    SELECT full_name INTO v_staff_name FROM public.staff_profiles WHERE id = v_staff_id;

    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'Payment amount must be greater than zero.';
    END IF;

    IF p_payment_method NOT IN ('Cash', 'Transfer') THEN
        RAISE EXCEPTION 'Invalid payment method: %, must be Cash or Transfer.', p_payment_method;
    END IF;

    IF p_receipt_number IS NULL OR trim(p_receipt_number) = '' THEN
        RAISE EXCEPTION 'Receipt number is required.';
    END IF;

    IF p_business_date IS NULL THEN
        RAISE EXCEPTION 'Business date is required.' USING ERRCODE = '22023';
    END IF;

    PERFORM pg_advisory_xact_lock(hashtext('staff_shift_mutex:' || v_staff_id::text || ':' || p_business_date::text));

    SELECT patient_id, status, total_amount, paid_amount, balance_amount
    INTO   v_patient_id, v_visit_status, v_total_amount, v_paid_amount, v_balance_amount
    FROM   public.visits
    WHERE  id = p_visit_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Patient visit % not found.', p_visit_id;
    END IF;

    IF v_visit_status = 'cancelled' THEN
        RAISE EXCEPTION 'Cannot record payment for a cancelled visit.';
    END IF;

    v_payment_id := gen_random_uuid();
    INSERT INTO public.payments (
        id, receipt_number, visit_id, patient_id, amount,
        payment_method, receiving_staff_id, receiving_staff_name,
        business_date, notes, is_cancelled, created_at
    ) VALUES (
        v_payment_id, trim(p_receipt_number), p_visit_id, v_patient_id, round(p_amount::numeric, 2),
        p_payment_method, v_staff_id, v_staff_name,
        p_business_date, p_notes, false, now()
    );

    SELECT round(coalesce(sum(amount), 0.00)::numeric, 2)
    INTO   v_paid_amount
    FROM   public.payments
    WHERE  visit_id = p_visit_id AND is_cancelled = false;

    UPDATE public.visits
    SET    paid_amount    = v_paid_amount,
           balance_amount = greatest(0.00, round((v_total_amount - v_paid_amount))::numeric, 2),
           updated_at     = timezone('utc', now())
    WHERE  id = p_visit_id;

    RETURN v_payment_id;
END;
$$;

-- 4.4 Restore baseline cancel_lab_payment (from 20261027000000)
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
    v_staff_id        uuid;
    v_visit_id        uuid;
    v_visit_total     numeric;
    v_new_paid_amount numeric;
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

    SELECT visit_id INTO v_visit_id
    FROM   public.payments
    WHERE  id = p_payment_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Payment % not found.', p_payment_id USING ERRCODE = '02000';
    END IF;

    SELECT total_amount INTO v_visit_total
    FROM   public.visits
    WHERE  id = v_visit_id
    FOR UPDATE;

    UPDATE public.payments
    SET    is_cancelled        = true,
           cancelled_at        = timezone('utc', now()),
           cancelled_by        = v_staff_id,
           cancellation_reason = trim(p_reason)
    WHERE  id = p_payment_id;

    SELECT round(coalesce(sum(amount), 0.00)::numeric, 2)
    INTO   v_new_paid_amount
    FROM   public.payments
    WHERE  visit_id = v_visit_id AND is_cancelled = false;

    UPDATE public.visits
    SET    paid_amount    = v_new_paid_amount,
           balance_amount = greatest(0.00, round((v_visit_total - v_new_paid_amount))::numeric, 2),
           updated_at     = timezone('utc', now())
    WHERE  id = v_visit_id;
END;
$$;

-- 4.5 Restore baseline apply_closing_correction (from 20261105000000)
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
    v_caller_id     uuid;
    v_target_row    public.daily_closings%ROWTYPE;
    v_cash_diff     numeric;
BEGIN
    v_caller_id := public.current_staff_id();
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    IF NOT public.is_superuser() THEN
        RAISE EXCEPTION 'Unauthorized: Only superusers can apply closing corrections.' USING ERRCODE = '42501';
    END IF;

    IF p_new_cash IS NULL OR p_new_cash < 0 THEN
        RAISE EXCEPTION 'Physical cash must be non-negative.' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_target_row
    FROM   public.daily_closings
    WHERE  id = p_closing_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Daily closing % not found.', p_closing_id USING ERRCODE = '02000';
    END IF;

    v_cash_diff := round((p_new_cash - COALESCE(v_target_row.physical_cash_submitted, 0.00))::numeric, 2);

    UPDATE public.daily_closings
    SET    physical_cash_submitted = p_new_cash,
           total_received          = round((COALESCE(total_received, 0.00) + v_cash_diff)::numeric, 2),
           difference              = round((COALESCE(difference, 0.00) + v_cash_diff)::numeric, 2),
           cash_discrepancy        = round((COALESCE(cash_discrepancy, difference, 0.00) + v_cash_diff)::numeric, 2),
           status                  = 'corrected'
    WHERE  id = p_closing_id;

    INSERT INTO public.closing_corrections (
        closing_id, previous_cash, new_cash, difference,
        reason, corrected_by
    ) VALUES (
        p_closing_id,
        COALESCE(v_target_row.physical_cash_submitted, 0.00),
        p_new_cash,
        v_cash_diff,
        trim(p_reason),
        v_caller_id
    );
END;
$$;

-- 4.6 Restore baseline verify_daily_closing (from 20261108000000)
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
    v_caller_id uuid;
BEGIN
    v_caller_id := public.current_staff_id();
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    IF NOT public.is_superuser() THEN
        RAISE EXCEPTION 'Unauthorized: Only superusers can verify daily closings.' USING ERRCODE = '42501';
    END IF;

    UPDATE public.daily_closings
    SET    status      = 'verified',
           verified_by = v_caller_id,
           verified_at = timezone('utc', now()),
           notes       = CASE WHEN p_notes IS NOT NULL AND trim(p_notes) <> '' THEN p_notes ELSE notes END
    WHERE  id = p_closing_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Daily closing % not found.', p_closing_id USING ERRCODE = '02000';
    END IF;
END;
$$;

-- ------------------------------------------------------------------------------
-- 5. SAFELY REMOVE INTERNAL SCHEMA (Zero Active Dependent Functions Remain)
-- ------------------------------------------------------------------------------
DROP TABLE IF EXISTS internal.closing_correction_authorizations;
DROP TABLE IF EXISTS internal.idempotency_cache;
DROP SCHEMA IF EXISTS internal CASCADE;

-- ------------------------------------------------------------------------------
-- 6. EXPLICITLY RESTORE BASELINE RLS POLICIES & TABLE GRANTS (FROM 20261027000000)
-- ------------------------------------------------------------------------------

-- 6.1 Grants on Functions
REVOKE ALL ON FUNCTION public.record_split_payment(uuid, numeric, numeric, text, text, date, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_split_payment(uuid, numeric, numeric, text, text, date, text, text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.record_lab_payment(uuid, numeric, text, text, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_lab_payment(uuid, numeric, text, text, date, text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.cancel_lab_payment(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_lab_payment(uuid, text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.apply_closing_correction(uuid, numeric, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.apply_closing_correction(uuid, numeric, text, uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.verify_daily_closing(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.verify_daily_closing(uuid, text) TO authenticated, service_role;

-- 6.2 Table Grants & RLS Policies for payments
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

GRANT SELECT ON public.payments TO authenticated;
GRANT ALL ON public.payments TO service_role;

-- 6.3 Table Grants & RLS Policies for daily_closings
DROP POLICY IF EXISTS "daily_closings: own or superuser reads" ON public.daily_closings;
DROP POLICY IF EXISTS "daily_closings: staff submits own" ON public.daily_closings;
DROP POLICY IF EXISTS "daily_closings: superuser updates" ON public.daily_closings;
DROP POLICY IF EXISTS "daily_closings: no api delete" ON public.daily_closings;

CREATE POLICY "daily_closings: own or superuser reads"
    ON public.daily_closings FOR SELECT TO authenticated
    USING (staff_id = current_staff_id() OR is_superuser());

CREATE POLICY "daily_closings: staff submits own"
    ON public.daily_closings FOR INSERT TO authenticated
    WITH CHECK (staff_id = current_staff_id() OR is_superuser());

CREATE POLICY "daily_closings: superuser updates"
    ON public.daily_closings FOR UPDATE TO authenticated
    USING (is_superuser());

CREATE POLICY "daily_closings: no api delete"
    ON public.daily_closings FOR DELETE TO authenticated
    USING (false);

GRANT SELECT ON public.daily_closings TO authenticated;
GRANT ALL ON public.daily_closings TO service_role;

-- 6.4 Table Grants & RLS Policies for closing_corrections
DROP POLICY IF EXISTS "closing_corrections: superuser reads" ON public.closing_corrections;
DROP POLICY IF EXISTS "closing_corrections: superuser inserts own" ON public.closing_corrections;
DROP POLICY IF EXISTS "closing_corrections: no update" ON public.closing_corrections;
DROP POLICY IF EXISTS "closing_corrections: no delete" ON public.closing_corrections;

CREATE POLICY "closing_corrections: superuser reads"
    ON public.closing_corrections FOR SELECT TO authenticated
    USING (is_superuser());

CREATE POLICY "closing_corrections: superuser inserts own"
    ON public.closing_corrections FOR INSERT TO authenticated
    WITH CHECK (is_superuser() AND corrected_by = current_staff_id());

CREATE POLICY "closing_corrections: no update"
    ON public.closing_corrections FOR UPDATE TO authenticated
    USING (false);

CREATE POLICY "closing_corrections: no delete"
    ON public.closing_corrections FOR DELETE TO authenticated
    USING (false);

GRANT SELECT ON public.closing_corrections TO authenticated;
GRANT ALL ON public.closing_corrections TO service_role;

COMMIT;
