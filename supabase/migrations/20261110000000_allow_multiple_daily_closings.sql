-- ==============================================================================
-- MIGRATION: 20261110000000_allow_multiple_daily_closings.sql
-- PURPOSE: Implement Client Decision Option A (Multiple Daily Cash Closings / Additional Cash)
--
-- Client Workflow:
--   Staff can submit multiple daily cash closings on the same business day.
--   Each submission represents ONLY the additional physical cash received since the previous submission.
--   Every submission is stored as a separate, immutable record with a unique ID.
--   Previous submissions are never overwritten or replaced.
--   Cumulative cash submitted is calculated by summing individual submission amounts.
-- ==============================================================================

-- SECTION 1 — DROP UNIQUE CONSTRAINT PER DAY
-- Allow multiple daily closing submissions per staff member on the same business date.
ALTER TABLE public.daily_closings
    DROP CONSTRAINT IF EXISTS unique_staff_closing_per_day;

-- Add index on (staff_id, business_date, submitted_at) for efficient chronological listing
CREATE INDEX IF NOT EXISTS idx_closings_staff_date_submitted
    ON public.daily_closings (staff_id, business_date, submitted_at DESC);

-- ==============================================================================
-- SECTION 2 — REPLACE submit_daily_closing() RPC
-- ==============================================================================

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
    -- Authenticate caller.
    v_caller_id := public.current_staff_id();
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    -- Normal staff may only submit for themselves. Superusers may submit on behalf of staff.
    IF NOT public.is_superuser() AND v_caller_id <> p_staff_id THEN
        RAISE EXCEPTION '[SECURITY] Staff may only submit their own daily closing.'
            USING ERRCODE = '42501';
    END IF;

    -- Validate input amounts.
    IF p_physical_cash < 0 OR p_physical_cash IS NULL THEN
        RAISE EXCEPTION 'Physical cash submitted cannot be negative or null.'
            USING ERRCODE = '22023';
    END IF;

    IF p_actual_transfer < 0 OR p_actual_transfer IS NULL THEN
        RAISE EXCEPTION 'Actual transfer amount cannot be negative or null.'
            USING ERRCODE = '22023';
    END IF;

    IF p_business_date > (now() AT TIME ZONE 'Africa/Lagos')::date THEN
        RAISE EXCEPTION 'business_date cannot be in the future (Africa/Lagos).'
            USING ERRCODE = '22023';
    END IF;

    -- Concurrency control: serialize submissions per staff per business date
    -- to prevent race conditions during multiple rapid submissions.
    PERFORM pg_advisory_xact_lock(
        hashtext('closing_mutex:' || p_staff_id::text || ':' || p_business_date::text)
    );

    -- Compute expected cash received by this staff member on this business date.
    SELECT coalesce(sum(amount), 0.00)
    INTO   v_expected_cash
    FROM   public.payments
    WHERE  receiving_staff_id = p_staff_id
      AND  business_date      = p_business_date
      AND  payment_method     = 'Cash'
      AND  is_cancelled       = false;

    -- Compute expected bank transfer payments received by this staff member on this business date.
    SELECT coalesce(sum(amount), 0.00)
    INTO   v_expected_transfer
    FROM   public.payments
    WHERE  receiving_staff_id = p_staff_id
      AND  business_date      = p_business_date
      AND  payment_method     IN ('Bank Transfer', 'Transfer')
      AND  is_cancelled       = false;

    -- Compute prior physical cash submitted today by this staff member.
    SELECT coalesce(sum(physical_cash_submitted), 0.00)
    INTO   v_prior_cash
    FROM   public.daily_closings
    WHERE  staff_id      = p_staff_id
      AND  business_date = p_business_date;

    -- Cumulative cash submitted including this incremental submission
    v_cumulative_cash := round((v_prior_cash + p_physical_cash)::numeric, 2);
    v_total_sales     := round((v_expected_cash + v_expected_transfer)::numeric, 2);
    v_total_received  := round((v_cumulative_cash + p_actual_transfer)::numeric, 2);
    v_difference      := round((v_total_received - v_total_sales)::numeric, 2);

    SELECT full_name INTO v_staff_name
    FROM   public.staff_profiles WHERE id = p_staff_id;

    -- Insert this incremental submission as a separate, distinct record.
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
        p_staff_id,
        v_staff_name,
        p_business_date,
        p_physical_cash,
        p_actual_transfer,
        v_expected_cash,
        v_expected_transfer,
        v_total_sales,
        v_total_received,
        v_difference,
        round((v_cumulative_cash - v_expected_cash)::numeric, 2),
        2,
        'submitted',
        now()
    )
    RETURNING id INTO v_closing_id;

    -- Record immutable audit log entry.
    INSERT INTO public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name, new_values, created_at
    ) VALUES (
        gen_random_uuid(),
        'SUBMIT_DAILY_CLOSING',
        'daily_closings',
        v_closing_id::text,
        v_caller_id,
        (SELECT full_name FROM public.staff_profiles WHERE id = v_caller_id),
        jsonb_build_object(
            'closing_id',               v_closing_id,
            'staff_id',                 p_staff_id,
            'business_date',            p_business_date,
            'physical_cash_incremental', p_physical_cash,
            'prior_cash_submitted',     v_prior_cash,
            'cumulative_cash_submitted', v_cumulative_cash,
            'expected_cash',            v_expected_cash,
            'option_type',              'OPTION_A_ADDITIONAL_CASH'
        ),
        now()
    );

    RETURN v_closing_id;
END;
$$;

-- Grant permissions
REVOKE ALL ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) FROM anon;
GRANT  EXECUTE ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) TO service_role;
