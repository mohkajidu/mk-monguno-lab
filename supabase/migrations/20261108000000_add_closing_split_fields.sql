-- =============================================================================
-- MIGRATION: 20261108000000_add_closing_split_fields
--
-- Purpose:
--   Support the client's updated daily closing workflow:
--     1. Staff submit actual Cash and Transfer amounts separately.
--     2. Total Received = Cash + Transfer  (computed automatically).
--     3. Difference = Total Received - Total Sales  (computed automatically).
--     4. Superuser can verify (approve) each closing.
--
-- Historical Data Safety:
--   New reconciliation fields default to NULL so existing historical closings
--   (created under the v1 cash-only system) remain intact with their authentic
--   ledger figures and are clearly distinguished via reconciliation_version IS NULL
--   rather than appearing with artificial 0.00 sales or differences.
--
-- Changes:
--   (a) Add nullable columns to daily_closings:
--         transfer_amount_submitted, expected_transfer,
--         total_sales, total_received, difference, reconciliation_version
--   (b) Replace submit_daily_closing() to accept p_actual_transfer and
--       populate all five figures plus reconciliation_version = 2 on insert.
--   (c) Create verify_daily_closing() (superuser only) with non-destructive
--       review_notes handling and re-verification rejection.
--   (d) Configure EXECUTE permissions for authenticated and service_role while
--       explicitly excluding anon and PUBLIC.
--
-- Safe to run multiple times (all ALTER TABLE use IF NOT EXISTS, and all
-- CREATE OR REPLACE FUNCTION is idempotent).
-- =============================================================================


-- =============================================================================
-- SECTION 1 — NEW COLUMNS ON daily_closings
-- =============================================================================

ALTER TABLE public.daily_closings
    ADD COLUMN IF NOT EXISTS transfer_amount_submitted numeric(14,2) DEFAULT NULL,
    ADD COLUMN IF NOT EXISTS expected_transfer         numeric(14,2) DEFAULT NULL,
    ADD COLUMN IF NOT EXISTS total_sales               numeric(14,2) DEFAULT NULL,
    ADD COLUMN IF NOT EXISTS total_received            numeric(14,2) DEFAULT NULL,
    ADD COLUMN IF NOT EXISTS difference                numeric(14,2) DEFAULT NULL,
    ADD COLUMN IF NOT EXISTS reconciliation_version    smallint      DEFAULT NULL;

COMMENT ON COLUMN public.daily_closings.transfer_amount_submitted IS
    'Actual bank transfer amount reported by staff at closing. NULL for pre-migration historical records.';
COMMENT ON COLUMN public.daily_closings.expected_transfer IS
    'System-recorded transfer payments for this staff member on this business date. NULL for pre-migration historical records.';
COMMENT ON COLUMN public.daily_closings.total_sales IS
    'Total system-recorded sales = expected_cash + expected_transfer. NULL for pre-migration historical records.';
COMMENT ON COLUMN public.daily_closings.total_received IS
    'Total actually received = physical_cash_submitted + transfer_amount_submitted. NULL for pre-migration historical records.';
COMMENT ON COLUMN public.daily_closings.difference IS
    'Net difference = total_received - total_sales. Negative = shortage, positive = surplus. NULL for pre-migration historical records.';
COMMENT ON COLUMN public.daily_closings.reconciliation_version IS
    'Schema version indicator: NULL = v1 legacy cash-only closing; 2 = v2 split cash/transfer reconciliation.';


-- =============================================================================
-- SECTION 2 — REPLACE submit_daily_closing()
--
-- Replaces the 3-argument version introduced in 20261105000000.
--
-- New signature (backwards-compatible default):
--   submit_daily_closing(
--       p_staff_id        uuid,
--       p_physical_cash   numeric,
--       p_business_date   date,
--       p_actual_transfer numeric DEFAULT 0
--   ) RETURNS uuid
--
-- The old 3-argument call still works because p_actual_transfer defaults to 0.
-- =============================================================================

DROP FUNCTION IF EXISTS public.submit_daily_closing(uuid, numeric, date);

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
    v_caller_id         uuid;
    v_expected_cash     numeric;
    v_expected_transfer numeric;
    v_total_sales       numeric;
    v_total_received    numeric;
    v_difference        numeric;
    v_closing_id        uuid;
    v_staff_name        text;
BEGIN
    -- Authenticate.
    v_caller_id := public.current_staff_id();
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    -- Normal staff may only submit for themselves.
    IF NOT public.is_superuser() AND v_caller_id <> p_staff_id THEN
        RAISE EXCEPTION '[SECURITY] Staff may only submit their own daily closing.'
            USING ERRCODE = '42501';
    END IF;

    -- Validate inputs.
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

    -- Concurrency control: serialize submissions per staff per business date.
    PERFORM pg_advisory_xact_lock(
        hashtext('closing_mutex:' || p_staff_id::text || ':' || p_business_date::text)
    );

    -- Duplicate-closing guard.
    IF EXISTS (
        SELECT 1 FROM public.daily_closings
        WHERE  staff_id      = p_staff_id
          AND  business_date = p_business_date
    ) THEN
        RAISE EXCEPTION 'A daily closing for staff % on % already exists. Repeated submissions are prohibited.',
            p_staff_id, p_business_date
            USING ERRCODE = '23505';
    END IF;

    -- Compute expected cash (Cash payments received by this staff, this date).
    SELECT coalesce(sum(amount), 0.00)
    INTO   v_expected_cash
    FROM   public.payments
    WHERE  receiving_staff_id = p_staff_id
      AND  business_date      = p_business_date
      AND  payment_method     = 'Cash'
      AND  is_cancelled       = false;

    -- Compute expected transfer (Bank Transfer payments received by this staff, this date).
    -- Matches production payment method 'Bank Transfer' as well as legacy 'Transfer'.
    SELECT coalesce(sum(amount), 0.00)
    INTO   v_expected_transfer
    FROM   public.payments
    WHERE  receiving_staff_id = p_staff_id
      AND  business_date      = p_business_date
      AND  payment_method     IN ('Bank Transfer', 'Transfer')
      AND  is_cancelled       = false;

    v_total_sales    := round((v_expected_cash + v_expected_transfer)::numeric, 2);
    v_total_received := round((p_physical_cash + p_actual_transfer)::numeric, 2);
    v_difference     := round((v_total_received - v_total_sales)::numeric, 2);

    SELECT full_name INTO v_staff_name
    FROM   public.staff_profiles WHERE id = p_staff_id;

    -- Insert closing with all five figures and version 2 indicator.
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
        round((p_physical_cash - v_expected_cash)::numeric, 2),
        2,
        'submitted',
        now()
    )
    RETURNING id INTO v_closing_id;

    -- Audit log.
    INSERT INTO public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name, new_values, created_at
    ) VALUES (
        gen_random_uuid(),
        'SUBMIT_DAILY_CLOSING',
        'daily_closings',
        v_closing_id::text,
        v_caller_id,
        v_staff_name,
        jsonb_build_object(
            'closing_id',                 v_closing_id,
            'business_date',              p_business_date,
            'physical_cash_submitted',    p_physical_cash,
            'transfer_amount_submitted',  p_actual_transfer,
            'expected_cash',              v_expected_cash,
            'expected_transfer',          v_expected_transfer,
            'total_sales',                v_total_sales,
            'total_received',             v_total_received,
            'difference',                 v_difference,
            'cash_discrepancy',           round((p_physical_cash - v_expected_cash)::numeric, 2),
            'reconciliation_version',     2
        ),
        now()
    );

    RETURN v_closing_id;
END;
$$;


-- =============================================================================
-- SECTION 3 — CREATE verify_daily_closing()
--
-- Signature:
--   verify_daily_closing(
--       p_closing_id uuid,
--       p_notes      text DEFAULT NULL
--   ) RETURNS void
--
-- Only an active superuser may call this.
-- Sets status = 'approved', records reviewed_by, reviewer_name, reviewed_at.
-- If p_notes is provided (non-empty), updates review_notes; otherwise preserves
-- existing review_notes using COALESCE.
-- Rejects re-verification of already approved closings.
-- =============================================================================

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


-- =============================================================================
-- SECTION 4 — GRANTS & PERMISSIONS
--
-- submit_daily_closing: callable by authenticated staff and service_role.
--   Enforces staff ownership or superuser status internally.
--   Explicitly revoked from PUBLIC and anon.
--
-- verify_daily_closing: callable by authenticated users and service_role.
--   Enforces is_superuser() check internally.
--   Explicitly revoked from PUBLIC and anon.
-- =============================================================================

-- submit_daily_closing permissions
REVOKE ALL ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) FROM anon;
GRANT  EXECUTE ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.submit_daily_closing(uuid, numeric, date, numeric) TO service_role;

-- verify_daily_closing permissions
REVOKE ALL ON FUNCTION public.verify_daily_closing(uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.verify_daily_closing(uuid, text) FROM anon;
GRANT  EXECUTE ON FUNCTION public.verify_daily_closing(uuid, text) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.verify_daily_closing(uuid, text) TO service_role;
