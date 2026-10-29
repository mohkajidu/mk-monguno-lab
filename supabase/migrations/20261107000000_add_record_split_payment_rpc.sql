-- ==============================================================================
-- Migration: 20261107000000_add_record_split_payment_rpc.sql
-- Description: Atomic Split Payment (Cash + Transfer) Transactional RPC
-- Prerequisite: 20261027000000_security_hardening.sql, 20261105000000_add_transactional_rpcs_and_security.sql
--
-- DO NOT APPLY TO PRODUCTION WITHOUT PRIOR REVIEW AND APPROVAL.
--
-- Solves the split-payment atomicity gap:
-- Recording cash and transfer payments in two separate network round-trips
-- creates a partial-commit vulnerability if the second call fails.
-- This function executes both payments, verification queuing, visit balance
-- recalculation, and audit logging in a single PostgreSQL ACID transaction.
-- ==============================================================================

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
    v_staff_id           uuid;
    v_staff_name         text;
    v_patient_id         uuid;
    v_cash_payment_id    uuid;
    v_transfer_payment_id uuid;
    v_visit_status       text;
    v_total_amount       numeric;
    v_paid_amount        numeric;
    v_balance_amount     numeric;
    v_total_split        numeric;
BEGIN
    -- 1. Caller Authentication
    v_staff_id := public.current_staff_id();
    IF v_staff_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required: active staff profile not found.'
            USING ERRCODE = '42501';
    END IF;

    SELECT full_name INTO v_staff_name
    FROM   public.staff_profiles
    WHERE  id = v_staff_id;

    -- 2. Input Validation
    IF p_cash_amount IS NULL OR p_cash_amount <= 0 THEN
        RAISE EXCEPTION 'Cash amount must be greater than zero in a split payment.'
            USING ERRCODE = '22023';
    END IF;

    IF p_transfer_amount IS NULL OR p_transfer_amount <= 0 THEN
        RAISE EXCEPTION 'Transfer amount must be greater than zero in a split payment.'
            USING ERRCODE = '22023';
    END IF;

    IF p_cash_receipt_number IS NULL OR trim(p_cash_receipt_number) = '' THEN
        RAISE EXCEPTION 'Cash receipt number is required.'
            USING ERRCODE = '22023';
    END IF;

    IF p_transfer_receipt_number IS NULL OR trim(p_transfer_receipt_number) = '' THEN
        RAISE EXCEPTION 'Transfer receipt number is required.'
            USING ERRCODE = '22023';
    END IF;

    IF p_cash_receipt_number = p_transfer_receipt_number THEN
        RAISE EXCEPTION 'Cash and Transfer receipt numbers must be distinct.'
            USING ERRCODE = '22023';
    END IF;

    IF p_business_date IS NULL THEN
        RAISE EXCEPTION 'Business date is required.'
            USING ERRCODE = '22023';
    END IF;

    IF p_business_date > (now() AT TIME ZONE 'Africa/Lagos')::date THEN
        RAISE EXCEPTION 'Cannot record payment for a future business date (%).'
            , p_business_date
            USING ERRCODE = '22023';
    END IF;

    -- 3. Idempotency Check (Duplicate receipt submission guard)
    IF EXISTS (
        SELECT 1 FROM public.payments
        WHERE receipt_number IN (p_cash_receipt_number, p_transfer_receipt_number)
    ) THEN
        RAISE EXCEPTION 'Duplicate payment receipt detected. One or both receipt numbers already exist.'
            USING ERRCODE = '23505';
    END IF;

    -- 4. Concurrency Control: Advisory Lock per cashier and business date
    PERFORM pg_advisory_xact_lock(hashtext('closing_mutex:' || v_staff_id::text || ':' || p_business_date::text));

    -- Revalidate daily closing state under advisory lock
    IF EXISTS (
        SELECT 1 FROM public.daily_closings
        WHERE staff_id = v_staff_id AND business_date = p_business_date
    ) THEN
        RAISE EXCEPTION 'Daily closing for % has already been submitted. Cannot record further payments.', p_business_date
            USING ERRCODE = '23514';
    END IF;

    -- 5. Lock Visit Row FOR UPDATE
    SELECT patient_id, status, total_amount, paid_amount, balance_amount
    INTO   v_patient_id, v_visit_status, v_total_amount, v_paid_amount, v_balance_amount
    FROM   public.patient_visits
    WHERE  id = p_visit_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Patient visit % not found.', p_visit_id
            USING ERRCODE = '02000';
    END IF;

    IF v_visit_status = 'cancelled' THEN
        RAISE EXCEPTION 'Cannot record payment for a cancelled visit.'
            USING ERRCODE = '23514';
    END IF;

    -- 6. Overpayment Guard
    v_total_split := round((p_cash_amount + p_transfer_amount)::numeric, 2);
    IF v_total_split > v_balance_amount THEN
        RAISE EXCEPTION 'Total split payment (%) exceeds outstanding visit balance (%). Overpayment is prohibited.',
            v_total_split, v_balance_amount
            USING ERRCODE = '23514';
    END IF;

    -- 7. Insert Cash Payment
    v_cash_payment_id := gen_random_uuid();
    INSERT INTO public.payments (
        id, receipt_number, visit_id, patient_id, amount,
        payment_method, receiving_staff_id, receiving_staff_name,
        business_date, notes, is_cancelled, created_at
    ) VALUES (
        v_cash_payment_id, p_cash_receipt_number, p_visit_id, v_patient_id, p_cash_amount,
        'Cash', v_staff_id, v_staff_name,
        p_business_date,
        CASE WHEN p_notes IS NOT NULL AND trim(p_notes) <> '' THEN p_notes || ' (Split Payment — Cash portion)' ELSE 'Split Payment — Cash portion' END,
        false, now()
    );

    -- 8. Insert Transfer Payment
    v_transfer_payment_id := gen_random_uuid();
    INSERT INTO public.payments (
        id, receipt_number, visit_id, patient_id, amount,
        payment_method, receiving_staff_id, receiving_staff_name,
        business_date, notes, is_cancelled, created_at
    ) VALUES (
        v_transfer_payment_id, p_transfer_receipt_number, p_visit_id, v_patient_id, p_transfer_amount,
        'Transfer', v_staff_id, v_staff_name,
        p_business_date,
        CASE WHEN p_notes IS NOT NULL AND trim(p_notes) <> '' THEN p_notes || ' (Split Payment — Transfer portion)' ELSE 'Split Payment — Transfer portion' END,
        false, now() + interval '1 millisecond'
    );

    -- 9. Insert Transfer Verification Queue Record
    INSERT INTO public.transfer_verifications (
        id, payment_id, status, created_at, updated_at
    ) VALUES (
        gen_random_uuid(), v_transfer_payment_id, 'pending', now(), now()
    );

    -- 10. Update Visit Balance & Status Atomically
    UPDATE public.patient_visits
    SET    paid_amount    = round((v_paid_amount + v_total_split)::numeric, 2),
           balance_amount = greatest(0.00, round((v_total_amount - (v_paid_amount + v_total_split))::numeric, 2)),
           status         = CASE WHEN v_visit_status = 'registered' THEN 'in_progress' ELSE v_visit_status END,
           updated_at     = now()
    WHERE  id = p_visit_id;

    -- 11. Write Audit Log
    INSERT INTO public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name,
        new_values, created_at
    ) VALUES (
        gen_random_uuid(), 'RECORD_PAYMENT', 'payments', v_cash_payment_id::text,
        v_staff_id, v_staff_name,
        jsonb_build_object(
            'type', 'SPLIT_PAYMENT',
            'cash_payment_id', v_cash_payment_id,
            'cash_receipt', p_cash_receipt_number,
            'cash_amount', p_cash_amount,
            'transfer_payment_id', v_transfer_payment_id,
            'transfer_receipt', p_transfer_receipt_number,
            'transfer_amount', p_transfer_amount,
            'total_split', v_total_split,
            'visit_id', p_visit_id
        ),
        now()
    );

    -- 12. Return Success Payload
    RETURN jsonb_build_object(
        'cash_payment_id', v_cash_payment_id,
        'transfer_payment_id', v_transfer_payment_id,
        'cash_receipt_number', p_cash_receipt_number,
        'transfer_receipt_number', p_transfer_receipt_number,
        'total_amount', v_total_split
    );
END;
$$;

-- Grant execution to authenticated users; function enforces staff active profile and business logic
REVOKE ALL ON FUNCTION public.record_split_payment(uuid, numeric, numeric, text, text, date, text, text) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.record_split_payment(uuid, numeric, numeric, text, text, date, text, text) TO authenticated;
