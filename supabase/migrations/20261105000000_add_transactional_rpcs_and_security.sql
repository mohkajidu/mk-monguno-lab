-- =============================================================================
-- Migration: 20261105000000_add_transactional_rpcs_and_security.sql
-- Prerequisites (in order):
--   20261025000000_init_lab_system.sql
--   20261027000000_security_hardening.sql
--   20261104000000_add_visit_nonce.sql
--
-- Purpose:
--   1. Add PostgreSQL sequences for deterministic, concurrency-safe visit and
--      receipt number allocation.
--   2. Provide SECURITY DEFINER RPCs that implement every privileged workflow
--      currently expressed as ad-hoc client-side operations in store.ts.
--   3. Enforce caller-identity checks inside the affected functions without
--      client-settable GUCs.
--   4. Provide a browser-callable verify_transfer_gateway that proves the
--      caller is an active superuser without exposing a service-role secret.
--
-- Schema prerequisite:
--   create_visit_with_orders() requires patient_visits.nonce, payload_hash,
--   and unique index uq_patient_visits_nonce, which are authoritatively
--   provided by prerequisite migration 20261104000000_add_visit_nonce.sql.
--
-- IMPORTANT — calculate_expected_cash:
--   The TypeScript function calculateExpectedCash() has no SQL counterpart.
--   submit_daily_closing() and apply_closing_correction() use an inline SQL
--   expression that implements the same rule:
--     SUM of non-cancelled Cash payments received by the staff member on the
--     given business_date.
--
-- Security model:
--   - All functions are SECURITY DEFINER with SET search_path = pg_catalog, public.
--   - Caller identity is always derived from auth.uid() / is_superuser().
--   - No custom GUC (app.*) is read or written by any function in this file.
--   - verify_transfer_gateway() is the ONLY browser-callable path to transfer
--     verification. The underlying verify_transfer() is kept private
--     (no GRANT to authenticated).
--
-- Rollback:
--   DROP FUNCTION IF EXISTS public.apply_closing_correction(uuid,numeric,text,uuid);
--   DROP FUNCTION IF EXISTS public.submit_daily_closing(uuid,numeric,date);
--   DROP FUNCTION IF EXISTS public.verify_transfer(uuid,text,uuid,text,text);
--   DROP FUNCTION IF EXISTS public.verify_transfer_gateway(uuid,text,text,text);
--   DROP FUNCTION IF EXISTS public.create_visit_with_orders(uuid,uuid[],text,text);
--   DROP FUNCTION IF EXISTS public.allocate_next_receipt_number();
--   DROP FUNCTION IF EXISTS public.allocate_next_visit_number();
--   DROP SEQUENCE IF EXISTS public.receipt_number_seq;
--   DROP SEQUENCE IF EXISTS public.visit_number_seq;
-- =============================================================================

BEGIN;

-- =============================================================================
-- SECTION 1 — SEQUENCES
-- =============================================================================

CREATE SEQUENCE IF NOT EXISTS public.visit_number_seq
    START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1;

CREATE SEQUENCE IF NOT EXISTS public.receipt_number_seq
    START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1;


-- =============================================================================
-- SECTION 2 — VISIT AND RECEIPT NUMBER ALLOCATORS
-- =============================================================================

-- Allocate a formatted visit number: VIS-YYYYMM-NNNN.
-- At seq > 9999 the number grows beyond 4 digits; this is intentional to
-- prevent collision rather than exhaustion errors.  If a fixed-width format is
-- required, add a boundary check and raise P0001 at the agreed limit.
CREATE OR REPLACE FUNCTION public.allocate_next_visit_number()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_seq  bigint;
    v_date text := to_char(current_date, 'YYYYMM');
BEGIN
    -- Only an active staff member or service_role may allocate numbers.
    IF public.current_staff_id() IS NULL
       AND coalesce(auth.role(), '') <> 'service_role'
    THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    SELECT nextval('public.visit_number_seq') INTO v_seq;
    RETURN 'VIS-' || v_date || '-' || lpad(v_seq::text, 4, '0');
END;
$$;

-- Allocate a formatted receipt number: REC-YYYYMM-NNNN.
CREATE OR REPLACE FUNCTION public.allocate_next_receipt_number()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_seq  bigint;
    v_date text := to_char(current_date, 'YYYYMM');
BEGIN
    IF public.current_staff_id() IS NULL
       AND coalesce(auth.role(), '') <> 'service_role'
    THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    SELECT nextval('public.receipt_number_seq') INTO v_seq;
    RETURN 'REC-' || v_date || '-' || lpad(v_seq::text, 4, '0');
END;
$$;


-- =============================================================================
-- SECTION 3 — create_visit_with_orders()
--
-- Idempotency design
-- ──────────────────
-- Canonical payload: a JSON object with keys "patient_id", "test_ids"
--   (sorted), and "notes". The hash is SHA-256 of the UTF-8 encoding of the
--   canonical JSON, encoded as hex.
--
-- Concurrency:
--   INSERT … ON CONFLICT (nonce) DO NOTHING is used instead of
--   SELECT FOR UPDATE, which cannot lock a row that does not yet exist.
--   After the INSERT attempt we always SELECT the row by nonce, so whether
--   this session inserted it or a concurrent session did, we get a stable id.
--
-- Payload mismatch:
--   If the nonce row exists but the stored payload_hash differs from the
--   hash of the new request, we raise a custom error so the caller knows
--   the nonce is being reused with a different request.
--
-- NOTE: Requires patient_visits.nonce and patient_visits.payload_hash
--       (added in 20261106000000_add_visit_nonce.sql).
-- =============================================================================

CREATE OR REPLACE FUNCTION public.create_visit_with_orders(
    p_patient_id uuid,
    p_test_ids   uuid[],
    p_notes      text,
    p_nonce      text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_staff_id     uuid;
    v_visit_id     uuid;
    v_existing_id  uuid;
    v_stored_hash  text;
    v_payload_hash text;
    v_sorted_ids   text;
    v_test_id      uuid;
    v_test_row     public.lab_tests%ROWTYPE;
BEGIN
    -- 1. Authenticate caller — must have an active staff profile.
    v_staff_id := public.current_staff_id();
    IF v_staff_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required: no active staff profile found.'
            USING ERRCODE = '42501';
    END IF;

    -- 2. Validate inputs.
    IF p_nonce IS NULL OR trim(p_nonce) = '' THEN
        RAISE EXCEPTION 'p_nonce is required and must not be blank.'
            USING ERRCODE = '22023';
    END IF;

    IF p_patient_id IS NULL THEN
        RAISE EXCEPTION 'p_patient_id is required.'
            USING ERRCODE = '22023';
    END IF;

    IF p_test_ids IS NULL OR array_length(p_test_ids, 1) IS NULL THEN
        RAISE EXCEPTION 'At least one test_id is required.'
            USING ERRCODE = '22023';
    END IF;

    -- 3. Compute canonical payload hash.
    --    Sort test IDs lexicographically so array order does not affect hash.
    SELECT string_agg(t::text, ',' ORDER BY t::text)
    INTO   v_sorted_ids
    FROM   unnest(p_test_ids) AS t;

    v_payload_hash := encode(
        sha256(
            jsonb_build_object(
                'patient_id', p_patient_id,
                'test_ids',   v_sorted_ids,
                'notes',      coalesce(p_notes, '')
            )::text::bytea
        ),
        'hex'
    );

    -- 4. Validate patient exists.
    IF NOT EXISTS (
        SELECT 1 FROM public.patients WHERE id = p_patient_id
    ) THEN
        RAISE EXCEPTION 'Patient % not found.', p_patient_id
            USING ERRCODE = 'P0002';
    END IF;

    -- 5. Validate every test_id exists and is active (or caller is superuser).
    FOR v_test_row IN
        SELECT * FROM public.lab_tests WHERE id = ANY(p_test_ids)
    LOOP
        IF NOT v_test_row.is_active AND NOT public.is_superuser() THEN
            RAISE EXCEPTION 'Test % (%) is inactive. Only superusers may order inactive tests.',
                v_test_row.code, v_test_row.id
                USING ERRCODE = '23514';
        END IF;
    END LOOP;

    -- Confirm every submitted ID actually exists in lab_tests.
    IF (
        SELECT count(*) FROM public.lab_tests WHERE id = ANY(p_test_ids)
    ) <> array_length(p_test_ids, 1) THEN
        RAISE EXCEPTION 'One or more test IDs are not found in the laboratory catalogue.'
            USING ERRCODE = 'P0002';
    END IF;

    -- 6. Idempotency — attempt insert; ON CONFLICT leaves the existing row.
    INSERT INTO public.patient_visits (
        patient_id,
        visit_number,
        notes,
        created_by,
        visit_date,
        status,
        nonce,
        payload_hash
    )
    VALUES (
        p_patient_id,
        public.allocate_next_visit_number(),
        p_notes,
        v_staff_id,
        current_date,
        'registered',
        p_nonce,
        v_payload_hash
    )
    ON CONFLICT (nonce) DO NOTHING;

    -- 7. Retrieve the definitive visit id (ours or a concurrent winner's).
    SELECT id, payload_hash
    INTO   v_existing_id, v_stored_hash
    FROM   public.patient_visits
    WHERE  nonce = p_nonce;

    -- 8. Payload mismatch — nonce reused with different request.
    IF v_stored_hash IS DISTINCT FROM v_payload_hash THEN
        RAISE EXCEPTION 'Idempotency key (nonce) has already been used with a different request payload. '
            'Use a fresh nonce for a new visit.'
            USING ERRCODE = 'P0001',
                  HINT = 'duplicate_nonce_payload_mismatch';
    END IF;

    -- 9. Check whether ordered_tests already exist for this visit.
    --    If the visit was newly inserted they will not; if it is a replay they will.
    IF EXISTS (
        SELECT 1 FROM public.ordered_tests WHERE visit_id = v_existing_id LIMIT 1
    ) THEN
        -- Replay: return the existing visit id without re-inserting orders.
        RETURN v_existing_id;
    END IF;

    -- 10. Insert ordered tests.
    --     The trigger trg_protect_ordered_tests_snapshot will overwrite
    --     price_snapshot, test_code and test_name from the current catalogue.
    --     This is correct for normal visit creation; historical imports MUST
    --     use the dedicated import_visit_with_orders() function (not yet
    --     implemented — see open defect D-01-IMPORT).
    FOREACH v_test_id IN ARRAY p_test_ids LOOP
        INSERT INTO public.ordered_tests (
            visit_id,
            test_id,
            ordering_staff_id
        ) VALUES (
            v_existing_id,
            v_test_id,
            v_staff_id
        );
        -- price_snapshot, test_code, test_name are stamped by the BEFORE INSERT trigger.
    END LOOP;

    -- 11. Audit log.
    INSERT INTO public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name, new_values, created_at
    )
    SELECT
        gen_random_uuid(),
        'CREATE_VISIT',
        'patient_visits',
        v_existing_id::text,
        v_staff_id,
        sp.full_name,
        jsonb_build_object(
            'patient_id',    p_patient_id,
            'test_count',    array_length(p_test_ids, 1),
            'nonce_prefix',  left(p_nonce, 8)  -- do not log the full nonce
        ),
        now()
    FROM public.staff_profiles sp
    WHERE sp.id = v_staff_id;

    RETURN v_existing_id;
END;
$$;


-- =============================================================================
-- SECTION 4 — verify_transfer() — PRIVATE, superuser-only
--
-- Authorization:
--   Uses is_superuser() which checks auth.uid() against staff_profiles.
--   This means the caller must be a Supabase-authenticated user whose JWT
--   sub matches a superuser staff profile. A bare service_role JWT has no
--   sub claim; auth.uid() returns NULL for it; is_superuser() returns false.
--   Therefore this function cannot be called by service_role alone — it
--   requires a real superuser user session.
--
--   The function is NOT granted to authenticated directly. The browser calls
--   verify_transfer_gateway() (Section 5) instead.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.verify_transfer(
    p_payment_id  uuid,
    p_status      text,
    p_verified_by uuid,
    p_bank_ref    text,
    p_notes       text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
    -- Caller must be an authenticated active superuser.
    IF NOT public.is_superuser() THEN
        RAISE EXCEPTION '[SECURITY] verify_transfer may only be called by an authenticated superuser.'
            USING ERRCODE = '42501';
    END IF;

    -- Status must be a valid value.
    IF p_status NOT IN ('verified', 'discrepancy') THEN
        RAISE EXCEPTION 'Invalid status "%". Must be "verified" or "discrepancy".', p_status
            USING ERRCODE = '22023';
    END IF;

    -- Confirm the transfer verification record exists.
    IF NOT EXISTS (
        SELECT 1 FROM public.transfer_verifications WHERE payment_id = p_payment_id
    ) THEN
        RAISE EXCEPTION 'No transfer verification record found for payment %.', p_payment_id
            USING ERRCODE = 'P0002';
    END IF;

    UPDATE public.transfer_verifications
    SET    status         = p_status,
           verified_by    = p_verified_by,
           verifier_name  = (SELECT full_name FROM public.staff_profiles WHERE id = p_verified_by),
           verified_at    = now(),
           bank_reference = p_bank_ref,
           notes          = p_notes,
           updated_at     = now()
    WHERE  payment_id = p_payment_id;

    -- Audit log.
    INSERT INTO public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name, new_values, created_at
    )
    SELECT
        gen_random_uuid(),
        'VERIFY_TRANSFER',
        'transfer_verifications',
        p_payment_id::text,
        p_verified_by,
        sp.full_name,
        jsonb_build_object('status', p_status, 'bank_reference', p_bank_ref),
        now()
    FROM public.staff_profiles sp
    WHERE sp.id = p_verified_by;
END;
$$;


-- =============================================================================
-- SECTION 5 — verify_transfer_gateway() — BROWSER-CALLABLE
--
-- This is the only function the browser should call for transfer verification.
-- It derives the superuser identity from the calling JWT (auth.uid()), checks
-- is_superuser(), and then calls verify_transfer() with the resolved staff id.
--
-- No service-role key is required or exposed in the browser.
-- Authorization is purely based on the Supabase auth JWT + staff_profiles.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.verify_transfer_gateway(
    p_payment_id uuid,
    p_status     text,
    p_bank_ref   text,
    p_notes      text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_staff_id uuid;
BEGIN
    -- Resolve the calling superuser's staff id.
    v_staff_id := public.current_staff_id();
    IF v_staff_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    -- is_superuser() re-checks auth.uid() against staff_profiles.
    IF NOT public.is_superuser() THEN
        RAISE EXCEPTION '[SECURITY] Transfer verification requires superuser role.'
            USING ERRCODE = '42501';
    END IF;

    -- Delegate to the private function.
    PERFORM public.verify_transfer(p_payment_id, p_status, v_staff_id, p_bank_ref, p_notes);
END;
$$;


-- =============================================================================
-- SECTION 6 — submit_daily_closing()
--
-- Expected-cash rule (matches calculateExpectedCash() in calculations.ts):
--   SUM of amount for non-cancelled Cash payments where:
--     receiving_staff_id = p_staff_id AND business_date = p_business_date
-- =============================================================================

CREATE OR REPLACE FUNCTION public.submit_daily_closing(
    p_staff_id      uuid,
    p_physical_cash numeric,
    p_business_date date
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_caller_id     uuid;
    v_expected_cash numeric;
    v_closing_id    uuid;
    v_staff_name    text;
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

    IF p_business_date > (now() AT TIME ZONE 'Africa/Lagos')::date THEN
        RAISE EXCEPTION 'business_date cannot be in the future (Africa/Lagos).'
            USING ERRCODE = '22023';
    END IF;

    -- Concurrency control: Acquire a transaction-level advisory lock per cashier and business date.
    -- This serializes closing submission with record_lab_payment() and cancel_lab_payment(),
    -- and eliminates race conditions between concurrent duplicate closing submissions.
    PERFORM pg_advisory_xact_lock(hashtext('closing_mutex:' || p_staff_id::text || ':' || p_business_date::text));

    -- Duplicate-closing guard (the UNIQUE constraint on (staff_id, business_date)
    -- will also catch this, but raising early gives a clearer error message).
    IF EXISTS (
        SELECT 1 FROM public.daily_closings
        WHERE  staff_id      = p_staff_id
          AND  business_date = p_business_date
    ) THEN
        RAISE EXCEPTION 'A daily closing for staff % on % already exists. Repeated submissions are prohibited.',
            p_staff_id, p_business_date
            USING ERRCODE = '23505';
    END IF;

    -- Compute expected cash using the same rule as calculateExpectedCash().
    SELECT coalesce(sum(amount), 0.00)
    INTO   v_expected_cash
    FROM   public.payments
    WHERE  receiving_staff_id = p_staff_id
      AND  business_date      = p_business_date
      AND  payment_method     = 'Cash'
      AND  is_cancelled       = false;

    SELECT full_name INTO v_staff_name
    FROM   public.staff_profiles WHERE id = p_staff_id;

    -- Insert closing.
    INSERT INTO public.daily_closings (
        staff_id,
        staff_name,
        business_date,
        physical_cash_submitted,
        expected_cash,
        cash_discrepancy,
        status,
        submitted_at
    ) VALUES (
        p_staff_id,
        v_staff_name,
        p_business_date,
        p_physical_cash,
        v_expected_cash,
        round((p_physical_cash - v_expected_cash)::numeric, 2),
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
            'business_date',          p_business_date,
            'physical_cash_submitted', p_physical_cash,
            'expected_cash',          v_expected_cash
        ),
        now()
    );

    RETURN v_closing_id;
END;
$$;


-- =============================================================================
-- SECTION 7 — apply_closing_correction()
--
-- Concurrency:
--   SELECT … FOR UPDATE on the daily_closings row serializes concurrent
--   correction attempts. The closing_corrections table has no unique
--   constraint on (closing_id, reason) by default; a repeated correction
--   with a new reason will be accepted. If exact-once semantics per reason
--   are required, add UNIQUE (closing_id, reason) to closing_corrections.
-- =============================================================================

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
    v_closing      public.daily_closings%ROWTYPE;
    v_authorizer   uuid;
    v_auth_name    text;
BEGIN
    -- Authenticate.
    v_authorizer := public.current_staff_id();
    IF v_authorizer IS NULL THEN
        RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
    END IF;

    -- Must be a superuser.
    IF NOT public.is_superuser() THEN
        RAISE EXCEPTION '[SECURITY] Closing corrections require superuser authorization.'
            USING ERRCODE = '42501';
    END IF;

    -- The authorized_by must be the calling superuser (prevents spoofing).
    IF p_authorized_by <> v_authorizer THEN
        RAISE EXCEPTION 'authorized_by must match the authenticated superuser.'
            USING ERRCODE = '22023';
    END IF;

    IF p_new_cash < 0 OR p_new_cash IS NULL THEN
        RAISE EXCEPTION 'New cash amount cannot be negative or null.'
            USING ERRCODE = '22023';
    END IF;

    IF p_reason IS NULL OR trim(p_reason) = '' THEN
        RAISE EXCEPTION 'Correction reason is required.'
            USING ERRCODE = '22023';
    END IF;

    -- Lock the closing row to serialize concurrent corrections.
    SELECT * INTO v_closing
    FROM   public.daily_closings
    WHERE  id = p_closing_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Daily closing % not found.', p_closing_id
            USING ERRCODE = 'P0002';
    END IF;

    SELECT full_name INTO v_auth_name
    FROM   public.staff_profiles WHERE id = v_authorizer;

    -- Insert correction record (immutable audit trail).
    INSERT INTO public.closing_corrections (
        closing_id,
        previous_cash_submitted,
        new_cash_submitted,
        reason,
        authorized_by,
        authorized_name,
        authorized_at
    ) VALUES (
        p_closing_id,
        v_closing.physical_cash_submitted,
        p_new_cash,
        p_reason,
        v_authorizer,
        v_auth_name,
        now()
    );

    -- Update the closing row.
    UPDATE public.daily_closings
    SET    physical_cash_submitted = p_new_cash,
           cash_discrepancy        = round((p_new_cash - v_closing.expected_cash)::numeric, 2),
           status                  = 'corrected',
           reviewed_by             = v_authorizer,
           reviewer_name           = v_auth_name,
           reviewed_at             = now()
    WHERE  id = p_closing_id;

    -- Audit log.
    INSERT INTO public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name, old_values, new_values, created_at
    ) VALUES (
        gen_random_uuid(),
        'CLOSING_CORRECTION',
        'daily_closings',
        p_closing_id::text,
        v_authorizer,
        v_auth_name,
        jsonb_build_object('physical_cash_submitted', v_closing.physical_cash_submitted),
        jsonb_build_object('physical_cash_submitted', p_new_cash, 'reason', p_reason),
        now()
    );
END;
$$;


-- =============================================================================
-- SECTION 8 — GRANTS AND REVOCATIONS
-- =============================================================================

-- allocate_next_visit_number: only authenticated staff should call this
-- (it is also called internally by create_visit_with_orders).
REVOKE ALL ON FUNCTION public.allocate_next_visit_number() FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.allocate_next_visit_number() TO authenticated;

-- allocate_next_receipt_number: same as above.
REVOKE ALL ON FUNCTION public.allocate_next_receipt_number() FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.allocate_next_receipt_number() TO authenticated;

-- create_visit_with_orders: any authenticated (active) staff member.
REVOKE ALL ON FUNCTION public.create_visit_with_orders(uuid, uuid[], text, text) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.create_visit_with_orders(uuid, uuid[], text, text) TO authenticated;

-- verify_transfer: PRIVATE — not callable from the browser.
-- The browser always goes through verify_transfer_gateway.
REVOKE ALL ON FUNCTION public.verify_transfer(uuid, text, uuid, text, text) FROM PUBLIC;
-- No GRANT — only callable by functions in the same SECURITY DEFINER chain.

-- verify_transfer_gateway: browser-callable, but internal guard enforces superuser.
REVOKE ALL ON FUNCTION public.verify_transfer_gateway(uuid, text, text, text) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.verify_transfer_gateway(uuid, text, text, text) TO authenticated;

-- submit_daily_closing: any authenticated staff member (function enforces ownership).
REVOKE ALL ON FUNCTION public.submit_daily_closing(uuid, numeric, date) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.submit_daily_closing(uuid, numeric, date) TO authenticated;

-- apply_closing_correction: only superusers (function enforces is_superuser()).
-- Granting to authenticated is acceptable because the function rejects non-superusers.
REVOKE ALL ON FUNCTION public.apply_closing_correction(uuid, numeric, text, uuid) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.apply_closing_correction(uuid, numeric, text, uuid) TO authenticated;

COMMIT;

-- =============================================================================
-- END OF MIGRATION 20261105000000_add_transactional_rpcs_and_security.sql
-- =============================================================================
