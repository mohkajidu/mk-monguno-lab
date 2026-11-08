-- =============================================================================
-- Migration: 20261115000000_streamline_transfer_payment.sql
-- Description:
--   Streamlines the Bank Transfer payment flow:
--   1. Updates transfer_verifications status check constraint to accept 'staff_confirmed'.
--   2. Cashier-recorded bank transfers complete immediately upon recording.
--   3. Inserts transfer_verifications with status = 'staff_confirmed' (instead of 'pending'),
--      recording the receiving cashier as the verifier with counter confirmation notes.
--   4. Eliminates the intrusive secondary superuser approval banner for routine counter payments.
--   5. Preserves full financial auditability, visit balance updates, and daily closing calculations.
-- =============================================================================

-- Step 1: Update check constraint on transfer_verifications
ALTER TABLE public.transfer_verifications 
  DROP CONSTRAINT IF EXISTS transfer_verifications_status_check;

ALTER TABLE public.transfer_verifications 
  ADD CONSTRAINT transfer_verifications_status_check 
  CHECK (status IN ('pending', 'verified', 'staff_confirmed', 'discrepancy'));

-- Step 2: Streamlined RPC function for recording split/transfer payments

CREATE OR REPLACE FUNCTION public.record_split_payment(
  p_visit_id                UUID,
  p_cash_amount             NUMERIC,
  p_transfer_amount         NUMERIC,
  p_cash_receipt_number     TEXT,
  p_transfer_receipt_number TEXT,
  p_business_date           DATE DEFAULT CURRENT_DATE,
  p_notes                   TEXT DEFAULT NULL,
  p_nonce                   TEXT DEFAULT NULL,
  p_patient_id              UUID DEFAULT NULL,
  p_receiving_staff_id      UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_caller_staff_id     UUID;
  v_target_staff_id     UUID;
  v_staff_name          TEXT;
  v_is_super            BOOLEAN;
  v_total_amount        NUMERIC(14, 2);
  v_effective_nonce     TEXT;
  v_request_hash        TEXT;
  v_cached_request_hash TEXT;
  v_cached_response     JSONB;
  v_visit_patient_id    UUID;
  v_visit_status        TEXT;
  v_visit_total         NUMERIC(14, 2);
  v_visit_paid          NUMERIC(14, 2);
  v_visit_balance       NUMERIC(14, 2);
  v_cash_payment_id     UUID := NULL;
  v_transfer_payment_id UUID := NULL;
BEGIN
  -- Step 1: Caller Authentication
  v_caller_staff_id := public.current_staff_id();
  IF v_caller_staff_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required: active staff profile not found' USING ERRCODE = '42501';
  END IF;

  SELECT public.is_superuser() INTO v_is_super;

  -- Step 2: Staff Identity Resolution & Authorization
  v_target_staff_id := COALESCE(p_receiving_staff_id, v_caller_staff_id);
  IF v_caller_staff_id <> v_target_staff_id AND NOT COALESCE(v_is_super, false) THEN
    RAISE EXCEPTION 'Unauthorized: Non-superusers cannot record payments on behalf of other staff members'
      USING ERRCODE = '42501';
  END IF;

  SELECT full_name INTO v_staff_name
  FROM public.staff_profiles
  WHERE id = v_target_staff_id;

  IF v_staff_name IS NULL THEN
    RAISE EXCEPTION 'Target receiving staff profile not found' USING ERRCODE = 'P0002';
  END IF;

  -- Step 3: Input Validation & Sanitization
  IF p_visit_id IS NULL THEN
    RAISE EXCEPTION 'Visit ID is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_business_date IS NULL THEN
    RAISE EXCEPTION 'Business date is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_cash_amount IS NULL OR p_cash_amount < 0.00 THEN
    RAISE EXCEPTION 'Cash amount cannot be negative or null' USING ERRCODE = '22023';
  END IF;

  IF p_transfer_amount IS NULL OR p_transfer_amount < 0.00 THEN
    RAISE EXCEPTION 'Transfer amount cannot be negative or null' USING ERRCODE = '22023';
  END IF;

  v_total_amount := round((p_cash_amount + p_transfer_amount)::numeric, 2);
  IF v_total_amount <= 0.00 THEN
    RAISE EXCEPTION 'Total payment amount must be strictly greater than zero' USING ERRCODE = '22023';
  END IF;

  IF p_cash_amount > 0.00 AND (p_cash_receipt_number IS NULL OR trim(p_cash_receipt_number) = '') THEN
    RAISE EXCEPTION 'Cash receipt number is required when cash amount is positive' USING ERRCODE = '22023';
  END IF;

  IF p_transfer_amount > 0.00 AND (p_transfer_receipt_number IS NULL OR trim(p_transfer_receipt_number) = '') THEN
    RAISE EXCEPTION 'Transfer receipt number is required when transfer amount is positive' USING ERRCODE = '22023';
  END IF;

  -- Step 4: Idempotency Resolution & Cache Checking
  v_effective_nonce := COALESCE(
    NULLIF(trim(p_nonce), ''),
    'AUTO-SPLIT-' || md5(
      p_visit_id::text || '|' ||
      p_cash_amount::text || '|' ||
      p_transfer_amount::text || '|' ||
      COALESCE(trim(p_cash_receipt_number), '') || '|' ||
      COALESCE(trim(p_transfer_receipt_number), '') || '|' ||
      p_business_date::text || '|' ||
      v_target_staff_id::text
    )
  );

  v_request_hash := md5(
    p_visit_id::text || '|' || 
    p_cash_amount::text || '|' || 
    p_transfer_amount::text || '|' || 
    COALESCE(trim(p_cash_receipt_number), '') || '|' || 
    COALESCE(trim(p_transfer_receipt_number), '') || '|' || 
    p_business_date::text || '|' || 
    COALESCE(trim(p_notes), '') || '|' ||
    COALESCE(p_patient_id::text, '') || '|' ||
    v_target_staff_id::text
  );

  SELECT request_hash, response
  INTO v_cached_request_hash, v_cached_response
  FROM internal.payment_requests
  WHERE nonce = v_effective_nonce;

  IF FOUND THEN
    IF v_cached_request_hash = v_request_hash THEN
      RETURN v_cached_response;
    ELSE
      RAISE EXCEPTION 'Idempotency conflict: Nonce "%" was previously used with different payment arguments', v_effective_nonce
        USING ERRCODE = '23505';
    END IF;
  END IF;

  -- Step 5: Acquire Shift Mutex Lock
  PERFORM pg_advisory_xact_lock(
    hashtext('staff_shift_mutex:' || v_target_staff_id::text || ':' || p_business_date::text)
  );

  -- Step 6: Acquire Parent Visit Row Lock
  SELECT patient_id, status, total_amount, paid_amount, balance_amount
  INTO v_visit_patient_id, v_visit_status, v_visit_total, v_visit_paid, v_visit_balance
  FROM public.patient_visits
  WHERE id = p_visit_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Patient visit % not found', p_visit_id USING ERRCODE = 'P0002';
  END IF;

  IF p_patient_id IS NOT NULL AND p_patient_id <> v_visit_patient_id THEN
    RAISE EXCEPTION 'Patient ID % does not match visit patient %', p_patient_id, v_visit_patient_id
      USING ERRCODE = '22023';
  END IF;

  IF v_visit_status = 'cancelled' THEN
    RAISE EXCEPTION 'Cannot record payment for a cancelled visit %', p_visit_id USING ERRCODE = '22023';
  END IF;

  -- Overpayment Guard
  IF v_total_amount > v_visit_balance THEN
    RAISE EXCEPTION 'Payment amount (₦%) exceeds outstanding visit balance (₦%)', v_total_amount, v_visit_balance
      USING ERRCODE = '22023';
  END IF;

  -- Step 7: Insert Payment Records with snapshot_status = 'open'
  IF p_cash_amount > 0 THEN
    INSERT INTO public.payments (
      receipt_number, visit_id, patient_id, amount, payment_method,
      business_date, notes, receiving_staff_id, receiving_staff_name,
      snapshot_status, closing_id, is_cancelled
    ) VALUES (
      trim(p_cash_receipt_number), p_visit_id, v_visit_patient_id, p_cash_amount, 'Cash',
      p_business_date, p_notes, v_target_staff_id, v_staff_name,
      'open', NULL, false
    ) RETURNING id INTO v_cash_payment_id;
  END IF;

  IF p_transfer_amount > 0 THEN
    INSERT INTO public.payments (
      receipt_number, visit_id, patient_id, amount, payment_method,
      business_date, notes, receiving_staff_id, receiving_staff_name,
      snapshot_status, closing_id, is_cancelled
    ) VALUES (
      trim(p_transfer_receipt_number), p_visit_id, v_visit_patient_id, p_transfer_amount, 'Transfer',
      p_business_date, p_notes, v_target_staff_id, v_staff_name,
      'open', NULL, false
    ) RETURNING id INTO v_transfer_payment_id;

    -- Add transfer verification queue entry marked as confirmed by the receiving cashier
    INSERT INTO public.transfer_verifications (
      payment_id, status, verified_by, verifier_name, verified_at, bank_reference, notes
    ) VALUES (
      v_transfer_payment_id,
      'staff_confirmed',
      v_target_staff_id,
      v_staff_name,
      timezone('utc', now()),
      trim(p_transfer_receipt_number),
      COALESCE(p_notes, 'Cashier confirmed bank transfer at counter')
    );
  END IF;

  -- Step 8: Update Parent Visit Balances
  v_visit_paid    := round((v_visit_paid + v_total_amount)::numeric, 2);
  v_visit_balance := round((v_visit_total - v_visit_paid)::numeric, 2);

  UPDATE public.patient_visits
  SET paid_amount    = v_visit_paid,
      balance_amount = v_visit_balance,
      status         = CASE 
                         WHEN v_visit_balance <= 0.00 AND status = 'pending' THEN 'completed'
                         ELSE status 
                       END,
      updated_at     = timezone('utc', now())
  WHERE id = p_visit_id;

  -- Construct Response
  v_cached_response := jsonb_build_object(
    'cash_payment_id',         v_cash_payment_id,
    'transfer_payment_id',     v_transfer_payment_id,
    'cash_receipt_number',     p_cash_receipt_number,
    'transfer_receipt_number', p_transfer_receipt_number,
    'total_amount',            v_total_amount,
    'new_visit_balance',       v_visit_balance,
    'business_date',           p_business_date,
    'receiving_staff_id',      v_target_staff_id
  );

  -- Step 9: Save Idempotency Nonce Record
  INSERT INTO internal.payment_requests (nonce, request_hash, response)
  VALUES (v_effective_nonce, v_request_hash, v_cached_response)
  ON CONFLICT (nonce) DO NOTHING;

  RETURN v_cached_response;
END;
$function$;

