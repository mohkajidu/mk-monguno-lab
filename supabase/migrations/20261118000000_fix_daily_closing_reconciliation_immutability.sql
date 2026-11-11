-- =============================================================================
-- MIGRATION: 20261118000000_fix_daily_closing_reconciliation_immutability.sql
-- DESCRIPTION:
--   Hardens public.reconcile_daily_closing() and public.verify_daily_closing()
--   with transaction-scoped authorization tokens.
--
-- PROBLEM RESOLVED:
--   In production, trg_daily_closings_protect_immutability executes
--   public.fn_protect_closing_immutability() before any UPDATE on daily_closings.
--   When a superuser reconciled or verified a closing, the trigger threw:
--     "Immutability violation: Daily closing <id> cannot be modified without
--      formal superuser correction authorization."
--   because the RPC did not register a transaction authorization token in
--   internal.closing_correction_authorizations.
--
-- SECURITY & IMMUTABILITY GUARANTEES:
--   1. The immutability trigger trg_daily_closings_protect_immutability is 100% PRESERVED.
--   2. Direct API updates from untrusted callers remain completely blocked.
--   3. Only authenticated active superusers (is_superuser() = true) can execute this RPC.
--   4. Token is registered in internal.closing_correction_authorizations matching
--      (closing_id, authorized_by, pg_current_xact_id()::text) with explicit conflict target.
--   5. Existing authorization token ownership is strictly verified against caller ID.
--   6. Token is strictly scoped to the target closing and deleted within the same transaction.
--   7. Preserves Level 1 shift mutex and Level 5 row lock sequence.
--   8. Preserves all original review-note handling and P0001 exception semantics.
--   9. Preserves all correction and audit logging in public.audit_logs.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. CANONICAL RECONCILIATION RPC: public.reconcile_daily_closing()
-- -----------------------------------------------------------------------------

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
    v_existing_authorizer  uuid;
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
    -- Acquire transaction-level advisory mutex to serialize shift operations.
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

    -- 9. Register Transaction Authorization Token (with post-insert ownership validation)
    INSERT INTO internal.closing_correction_authorizations (
        closing_id,
        authorized_by,
        xact_id
    ) VALUES (
        p_closing_id,
        v_reviewer_id,
        pg_current_xact_id()::text
    )
    ON CONFLICT (closing_id, xact_id) DO NOTHING;

    SELECT authorized_by INTO v_existing_authorizer
    FROM internal.closing_correction_authorizations
    WHERE closing_id = p_closing_id AND xact_id = pg_current_xact_id()::text;

    IF NOT FOUND OR v_existing_authorizer IS DISTINCT FROM v_reviewer_id THEN
        RAISE EXCEPTION 'Authorization ownership conflict: Daily closing % authorization token cannot be verified for staff %',
            p_closing_id, v_reviewer_id
            USING ERRCODE = '42501';
    END IF;

    -- 10. Update Daily Closing Record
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

    -- 11. Clean Up Transaction Authorization Token
    -- Scoped strictly to the target closing and current transaction
    DELETE FROM internal.closing_correction_authorizations
    WHERE xact_id = pg_current_xact_id()::text
      AND closing_id = p_closing_id;

    -- 12. Audit Trail Logging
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

-- Permissions for reconcile_daily_closing
REVOKE ALL ON FUNCTION public.reconcile_daily_closing(uuid, numeric, text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.reconcile_daily_closing(uuid, numeric, text) TO authenticated, service_role;


-- -----------------------------------------------------------------------------
-- 2. CANONICAL VERIFICATION RPC: public.verify_daily_closing()
-- -----------------------------------------------------------------------------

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
    v_verifier_id         uuid;
    v_verifier_name       text;
    v_is_super            boolean;
    v_meta_staff_id       uuid;
    v_meta_business_date  date;
    v_target_closing      public.daily_closings%ROWTYPE;
    v_effective_notes     text;
    v_existing_authorizer uuid;
BEGIN
    -- 1. Authentication & Authorization
    v_verifier_id := public.current_staff_id();
    IF v_verifier_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    SELECT public.is_superuser() INTO v_is_super;
    IF NOT COALESCE(v_is_super, false) THEN
        RAISE EXCEPTION '[SECURITY] Only a superuser can verify daily closings.' USING ERRCODE = '42501';
    END IF;

    IF p_closing_id IS NULL THEN
        RAISE EXCEPTION 'Closing ID is required.' USING ERRCODE = '22023';
    END IF;

    SELECT full_name INTO v_verifier_name
    FROM   public.staff_profiles
    WHERE  id = v_verifier_id;

    -- 2. Target Closing Initial Read
    SELECT staff_id, business_date
    INTO   v_meta_staff_id, v_meta_business_date
    FROM   public.daily_closings
    WHERE  id = p_closing_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Daily closing % not found.', p_closing_id USING ERRCODE = 'P0002';
    END IF;

    -- 3. Acquire Shift Mutex
    PERFORM pg_advisory_xact_lock(
        hashtext('staff_shift_mutex:' || v_meta_staff_id::text || ':' || v_meta_business_date::text)
    );

    -- 4. Row-Level Lock
    SELECT * INTO v_target_closing
    FROM   public.daily_closings
    WHERE  id = p_closing_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Daily closing % not found.', p_closing_id USING ERRCODE = 'P0002';
    END IF;

    -- Re-verify status under row lock (restores original P0001 exception behavior)
    IF v_target_closing.status = 'approved' THEN
        RAISE EXCEPTION 'Daily closing % has already been verified and approved.', p_closing_id
            USING ERRCODE = 'P0001';
    END IF;

    -- Determine effective review notes (restores original preservation behavior)
    v_effective_notes := COALESCE(NULLIF(trim(p_notes), ''), v_target_closing.review_notes);

    -- 5. Register Transaction Authorization Token (with post-insert ownership validation)
    INSERT INTO internal.closing_correction_authorizations (
        closing_id,
        authorized_by,
        xact_id
    ) VALUES (
        p_closing_id,
        v_verifier_id,
        pg_current_xact_id()::text
    )
    ON CONFLICT (closing_id, xact_id) DO NOTHING;

    SELECT authorized_by INTO v_existing_authorizer
    FROM internal.closing_correction_authorizations
    WHERE closing_id = p_closing_id AND xact_id = pg_current_xact_id()::text;

    IF NOT FOUND OR v_existing_authorizer IS DISTINCT FROM v_verifier_id THEN
        RAISE EXCEPTION 'Authorization ownership conflict: Daily closing % authorization token cannot be verified for staff %',
            p_closing_id, v_verifier_id
            USING ERRCODE = '42501';
    END IF;

    -- 6. Update Closing Record
    UPDATE public.daily_closings
    SET    status        = 'approved',
           reviewed_by   = v_verifier_id,
           reviewer_name = v_verifier_name,
           reviewed_at   = now(),
           review_notes  = v_effective_notes
    WHERE  id = p_closing_id;

    -- 7. Clean Up Transaction Authorization Token
    DELETE FROM internal.closing_correction_authorizations
    WHERE xact_id = pg_current_xact_id()::text
      AND closing_id = p_closing_id;

    -- 8. Audit Trail Logging (preserves original effective review notes)
    INSERT INTO public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name, new_values, created_at
    ) VALUES (
        gen_random_uuid(),
        'VERIFY_DAILY_CLOSING',
        'daily_closings',
        p_closing_id::text,
        v_verifier_id,
        v_verifier_name,
        jsonb_build_object(
            'closing_id',   p_closing_id,
            'status',       'approved',
            'reviewed_by',  v_verifier_id,
            'review_notes', v_effective_notes
        ),
        now()
    );
END;
$$;

-- Permissions for verify_daily_closing
REVOKE ALL ON FUNCTION public.verify_daily_closing(uuid, text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.verify_daily_closing(uuid, text) TO authenticated, service_role;
