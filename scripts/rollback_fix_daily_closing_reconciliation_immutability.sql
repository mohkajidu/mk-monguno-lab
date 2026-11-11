-- =============================================================================
-- MK MONGUNO MEDICAL DIAGNOSTIC LABORATORY
-- RECOVERY ROLLBACK SCRIPT: REVERT RECONCILIATION IMMUTABILITY MIGRATION
-- Target: Supabase Project xwgklvagvbszvhfnaayl
-- Purpose: Restores the exact, verbatim pre-deployment definitions of
--          reconcile_daily_closing() (from 20261116000000) and
--          verify_daily_closing() (from 20261108000000).
-- Mode: Transactional (Single atomic transaction with lock_timeout)
-- =============================================================================

BEGIN;

-- Step 1: Set local lock timeout
SET LOCAL lock_timeout = '10s';

-- Step 2: Verbatim restoration of public.reconcile_daily_closing() (from 20261116000000)
CREATE OR REPLACE FUNCTION public.reconcile_daily_closing(
    p_closing_id        uuid,
    p_actual_transfer   numeric,
    p_notes             text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_reviewer_id          uuid;
    v_reviewer_name        text;
    v_target_staff_id      uuid;
    v_target_business_date date;
    v_closing              public.daily_closings%ROWTYPE;
    v_effective_notes      text;
    v_cumulative_cash      numeric;
    v_expected_cash        numeric;
    v_expected_transfer    numeric;
    v_total_sales          numeric;
    v_total_received       numeric;
    v_difference           numeric;
    v_cash_discrepancy     numeric;
BEGIN
    -- 1. Input Validation
    IF p_actual_transfer IS NULL OR p_actual_transfer < 0 THEN
        RAISE EXCEPTION 'Actual bank transfer amount cannot be negative or null.'
            USING ERRCODE = '22023';
    END IF;

    -- 2. Authentication & Authorization
    v_reviewer_id := public.current_staff_id();
    IF v_reviewer_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    IF NOT public.is_superuser() THEN
        RAISE EXCEPTION '[SECURITY] Only a superuser can reconcile daily closings.'
            USING ERRCODE = '42501';
    END IF;

    -- 3. Target Closing Initial Read (Extract staff_id and business_date for advisory lock)
    SELECT staff_id, business_date
    INTO   v_target_staff_id, v_target_business_date
    FROM   public.daily_closings
    WHERE  id = p_closing_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Daily closing % not found.', p_closing_id
            USING ERRCODE = 'P0002';
    END IF;

    -- 4. Shared Shift Advisory Lock
    -- Acquire the exact same transaction-level advisory mutex used in production
    -- by submit_daily_closing() and record_split_payment() to serialize shift operations.
    PERFORM pg_advisory_xact_lock(
        hashtext('staff_shift_mutex:' || v_target_staff_id::text || ':' || v_target_business_date::text)
    );

    -- 5. Row-Level Lock & Target Record Revalidation
    SELECT * INTO v_closing
    FROM   public.daily_closings
    WHERE  id = p_closing_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Daily closing % not found.', p_closing_id
            USING ERRCODE = 'P0002';
    END IF;

    -- State Validation: Prevent repeated reconciliation of already approved closings
    IF v_closing.status = 'approved' THEN
        RAISE EXCEPTION 'Daily closing % has already been reconciled and approved.', p_closing_id
            USING ERRCODE = 'P0001';
    END IF;

    -- 6. Deterministic Latest Submission Validation
    -- Enforce that only the latest submission can be reconciled.
    -- Uses (submitted_at, id) tuple comparison for a strict, deterministic tie-breaker.
    IF EXISTS (
        SELECT 1
        FROM   public.daily_closings
        WHERE  staff_id      = v_closing.staff_id
          AND  business_date = v_closing.business_date
          AND  (submitted_at, id) > (v_closing.submitted_at, v_closing.id)
    ) THEN
        RAISE EXCEPTION 'Daily closing % is not the latest submission for staff member % on business date %. Only the latest closing can be reconciled.',
            p_closing_id, v_closing.staff_id, v_closing.business_date
            USING ERRCODE = '22023';
    END IF;

    SELECT full_name INTO v_reviewer_name
    FROM   public.staff_profiles
    WHERE  id = v_reviewer_id;

    -- 7. Calculate cumulative physical cash submitted by this staff member on this business date
    SELECT coalesce(sum(physical_cash_submitted), 0.00)
    INTO   v_cumulative_cash
    FROM   public.daily_closings
    WHERE  staff_id      = v_closing.staff_id
      AND  business_date = v_closing.business_date;

    -- 8. Retrieve Authoritative Expected Sales Figures
    -- In production, expected_cash is NOT NULL DEFAULT 0.00: preserve stored snapshot directly (including genuine 0.00).
    v_expected_cash     := v_closing.expected_cash;

    -- expected_transfer is nullable: preserve stored snapshot if present (including genuine 0.00).
    -- Fallback triggers ONLY on legacy NULL records, with created_at bounded by closing submission timestamp.
    v_expected_transfer := v_closing.expected_transfer;

    IF v_expected_transfer IS NULL THEN
        SELECT coalesce(sum(amount), 0.00)
        INTO   v_expected_transfer
        FROM   public.payments
        WHERE  receiving_staff_id = v_closing.staff_id
          AND  business_date      = v_closing.business_date
          AND  lower(trim(payment_method)) IN ('transfer', 'bank transfer', 'pos')
          AND  is_cancelled       = false
          AND  created_at        <= v_closing.submitted_at;
    END IF;

    -- Compute authoritative financial formulas
    v_total_sales      := round((v_expected_cash + v_expected_transfer)::numeric, 2);
    v_total_received   := round((v_cumulative_cash + p_actual_transfer)::numeric, 2);
    v_difference       := round((v_total_received - v_total_sales)::numeric, 2);
    v_cash_discrepancy := round((v_cumulative_cash - v_expected_cash)::numeric, 2);

    -- Preserve existing notes if new notes are empty
    v_effective_notes := coalesce(nullif(trim(p_notes), ''), v_closing.review_notes);

    -- 6. Update Daily Closing Record
    UPDATE public.daily_closings
    SET    transfer_amount_submitted = round(p_actual_transfer::numeric, 2),
           total_sales               = v_total_sales,
           total_received            = v_total_received,
           difference                = v_difference,
           cash_discrepancy          = v_cash_discrepancy,
           reconciliation_version    = 2,
           status                    = 'approved',
           reviewed_by               = v_reviewer_id,
           reviewer_name             = v_reviewer_name,
           reviewed_at               = now(),
           review_notes              = v_effective_notes
    WHERE  id = p_closing_id;

    -- 7. Audit Trail Logging
    INSERT INTO public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name, old_values, new_values, created_at
    ) VALUES (
        gen_random_uuid(),
        'RECONCILE_DAILY_CLOSING',
        'daily_closings',
        p_closing_id::text,
        v_reviewer_id,
        v_reviewer_name,
        jsonb_build_object(
            'closing_id',                p_closing_id,
            'status',                    v_closing.status,
            'transfer_amount_submitted', v_closing.transfer_amount_submitted,
            'total_received',            v_closing.total_received,
            'difference',                v_closing.difference
        ),
        jsonb_build_object(
            'closing_id',                p_closing_id,
            'status',                    'approved',
            'transfer_amount_submitted', round(p_actual_transfer::numeric, 2),
            'cumulative_cash_submitted', v_cumulative_cash,
            'total_sales',               v_total_sales,
            'total_received',            v_total_received,
            'difference',                v_difference,
            'reviewed_by',               v_reviewer_id,
            'reviewer_name',             v_reviewer_name,
            'review_notes',              v_effective_notes
        ),
        now()
    );
END;
$$;

-- Permissions
REVOKE ALL ON FUNCTION public.reconcile_daily_closing(uuid, numeric, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reconcile_daily_closing(uuid, numeric, text) FROM anon;
GRANT  EXECUTE ON FUNCTION public.reconcile_daily_closing(uuid, numeric, text) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.reconcile_daily_closing(uuid, numeric, text) TO service_role;

-- Step 3: Verbatim restoration of public.verify_daily_closing() (from 20261108000000)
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
    v_effective_notes text;
BEGIN
    -- Authenticate.
    v_reviewer_id := public.current_staff_id();
    IF v_reviewer_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    -- Must be active superuser.
    IF NOT public.is_superuser() THEN
        RAISE EXCEPTION '[SECURITY] Only a superuser can verify daily closings.'
            USING ERRCODE = '42501';
    END IF;

    -- Lock the closing row to prevent concurrent verifications.
    SELECT * INTO v_closing
    FROM   public.daily_closings
    WHERE  id = p_closing_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Daily closing % not found.', p_closing_id
            USING ERRCODE = 'P0002';
    END IF;

    -- Prevent repeated verification of already approved closings.
    IF v_closing.status = 'approved' THEN
        RAISE EXCEPTION 'Daily closing % has already been verified and approved.', p_closing_id
            USING ERRCODE = 'P0001';
    END IF;

    SELECT full_name INTO v_reviewer_name
    FROM   public.staff_profiles WHERE id = v_reviewer_id;

    -- Determine effective review notes: preserve existing notes when new note is omitted/null/empty.
    v_effective_notes := COALESCE(NULLIF(trim(p_notes), ''), v_closing.review_notes);

    -- Mark closing as approved.
    UPDATE public.daily_closings
    SET    status        = 'approved',
           reviewed_by   = v_reviewer_id,
           reviewer_name = v_reviewer_name,
           reviewed_at   = now(),
           review_notes  = v_effective_notes
    WHERE  id = p_closing_id;

    -- Audit log.
    INSERT INTO public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name, new_values, created_at
    ) VALUES (
        gen_random_uuid(),
        'VERIFY_DAILY_CLOSING',
        'daily_closings',
        p_closing_id::text,
        v_reviewer_id,
        v_reviewer_name,
        jsonb_build_object(
            'closing_id',   p_closing_id,
            'status',       'approved',
            'reviewed_by',  v_reviewer_id,
            'review_notes', v_effective_notes
        ),
        now()
    );
END;
$$;

REVOKE ALL ON FUNCTION public.verify_daily_closing(uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.verify_daily_closing(uuid, text) FROM anon;
GRANT  EXECUTE ON FUNCTION public.verify_daily_closing(uuid, text) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.verify_daily_closing(uuid, text) TO service_role;

-- Step 4: Verification of restored functions
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.routines
        WHERE routine_schema = 'public' AND routine_name = 'reconcile_daily_closing'
    ) THEN
        RAISE EXCEPTION 'ROLLBACK VERIFICATION FAILED: reconcile_daily_closing not found';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.routines
        WHERE routine_schema = 'public' AND routine_name = 'verify_daily_closing'
    ) THEN
        RAISE EXCEPTION 'ROLLBACK VERIFICATION FAILED: verify_daily_closing not found';
    END IF;

    RAISE NOTICE 'ROLLBACK SUCCESSFUL: reconcile_daily_closing and verify_daily_closing restored to pre-deployment baseline.';
END $$;

COMMIT;
