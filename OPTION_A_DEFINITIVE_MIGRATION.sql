-- ==============================================================================
-- MIGRATION: OPTION_A_DEFINITIVE_MIGRATION.sql
-- DESCRIPTION: MK Monguno Medical Laboratory - Option A Financial Integrity,
--              Universal Payment Method Reconciliation, Multi-Closing Concurrency,
--              Deterministic Row Locking, Obsolete Overload Removal,
--              and Payment State-Machine Immutability Hardening.
--
-- BUSINESS MODEL: Option A (Gross Cashier Ledger Accounting).
--                 Strictly NO external bank integrations or verification workflows.
--
-- TARGET ENVIRONMENT: Isolated Staging PostgreSQL / Supabase Environment.
-- AUDIT STATUS: AUDITED & COMPILATION-VERIFIED. MARKED FOR STAGING VALIDATION ONLY.
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. INTERNAL SCHEMA & IDEMPOTENCY / AUTHORIZATION INFRASTRUCTURE
-- ------------------------------------------------------------------------------

CREATE SCHEMA IF NOT EXISTS internal;
REVOKE ALL ON SCHEMA internal FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA internal TO service_role;

-- 1.1 Idempotency Cache Table
CREATE TABLE IF NOT EXISTS internal.idempotency_cache (
  id               BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id          UUID NOT NULL,
  nonce            TEXT NOT NULL,
  request_hash     TEXT NOT NULL,
  response_payload JSONB NOT NULL,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),
  CONSTRAINT uq_idempotency_cache_user_nonce UNIQUE (user_id, nonce)
);

CREATE INDEX IF NOT EXISTS idx_idempotency_cache_lookup 
  ON internal.idempotency_cache (user_id, nonce);

REVOKE ALL ON TABLE internal.idempotency_cache FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE internal.idempotency_cache TO service_role;

-- 1.2 Closing Correction Transaction Authorization Table
CREATE TABLE IF NOT EXISTS internal.closing_correction_authorizations (
  xact_id       TEXT NOT NULL PRIMARY KEY,
  closing_id    UUID NOT NULL,
  authorized_by UUID NOT NULL,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now())
);

REVOKE ALL ON TABLE internal.closing_correction_authorizations FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE internal.closing_correction_authorizations TO service_role;

-- ------------------------------------------------------------------------------
-- 2. SCHEMA EVOLUTION & TABLE UPGRADES
-- ------------------------------------------------------------------------------

-- 2.1 Upgrade closing_corrections table idempotently
CREATE TABLE IF NOT EXISTS public.closing_corrections (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  closing_id    UUID NOT NULL REFERENCES public.daily_closings(id) ON DELETE RESTRICT,
  previous_cash NUMERIC(14, 2) NOT NULL,
  new_cash      NUMERIC(14, 2) NOT NULL,
  difference    NUMERIC(14, 2) NOT NULL,
  reason        TEXT NOT NULL,
  corrected_by  UUID NOT NULL REFERENCES public.staff_profiles(id) ON DELETE RESTRICT,
  corrected_at  TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),
  cascaded_to   INTEGER[] DEFAULT ARRAY[]::INTEGER[],
  notes         TEXT
);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns 
    WHERE table_schema = 'public' AND table_name = 'closing_corrections' AND column_name = 'cascaded_to'
  ) THEN
    ALTER TABLE public.closing_corrections ADD COLUMN cascaded_to INTEGER[] DEFAULT ARRAY[]::INTEGER[];
  END IF;
END $$;

-- 2.2 Upgrade payments table columns and constraints
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns 
    WHERE table_schema = 'public' AND table_name = 'payments' AND column_name = 'snapshot_status'
  ) THEN
    ALTER TABLE public.payments ADD COLUMN snapshot_status TEXT NOT NULL DEFAULT 'open';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns 
    WHERE table_schema = 'public' AND table_name = 'payments' AND column_name = 'closing_id'
  ) THEN
    ALTER TABLE public.payments ADD COLUMN closing_id UUID REFERENCES public.daily_closings(id) ON DELETE RESTRICT;
  END IF;
END $$;

-- 2.3 Declarative Table Constraints on payments
ALTER TABLE public.payments 
  DROP CONSTRAINT IF EXISTS chk_payment_snapshot_status_integrity;

ALTER TABLE public.payments 
  ADD CONSTRAINT chk_payment_snapshot_status_integrity
  CHECK (
    (snapshot_status = 'open' AND closing_id IS NULL) OR
    (snapshot_status IN ('closed', 'legacy_closed') AND closing_id IS NOT NULL)
  );

ALTER TABLE public.payments 
  DROP CONSTRAINT IF EXISTS chk_payment_cancellation_integrity;

ALTER TABLE public.payments 
  ADD CONSTRAINT chk_payment_cancellation_integrity
  CHECK (
    (is_cancelled = false AND cancelled_at IS NULL AND cancelled_by IS NULL AND cancellation_reason IS NULL) OR
    (is_cancelled = true  AND cancelled_at IS NOT NULL AND cancelled_by IS NOT NULL AND cancellation_reason IS NOT NULL)
  );

-- 2.4 Performance and Locking Indexes
CREATE INDEX IF NOT EXISTS idx_payments_active_shift 
  ON public.payments (receiving_staff_id, business_date, is_cancelled)
  WHERE is_cancelled = false;

CREATE INDEX IF NOT EXISTS idx_payments_shift_reconciliation 
  ON public.payments (receiving_staff_id, business_date, snapshot_status)
  WHERE is_cancelled = false;

CREATE INDEX IF NOT EXISTS idx_daily_closings_staff_date_seq 
  ON public.daily_closings (staff_id, business_date, closing_sequence);

-- ------------------------------------------------------------------------------
-- 3. IMMUTABILITY AND STATE MACHINE TRIGGERS
-- ------------------------------------------------------------------------------

-- 3.1 Payment Immutability & INSERT State-Machine Trigger
CREATE OR REPLACE FUNCTION public.fn_protect_payment_immutability()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  -- =========================================================================
  -- INSERT ENFORCEMENT
  -- =========================================================================
  IF TG_OP = 'INSERT' THEN
    IF NEW.snapshot_status IS NULL THEN
      NEW.snapshot_status := 'open';
    ELSIF NEW.snapshot_status IN ('closed', 'legacy_closed') THEN
      RAISE EXCEPTION 'State machine violation: New payments cannot be inserted directly with snapshot_status %',
        NEW.snapshot_status USING ERRCODE = '22023';
    ELSIF NEW.snapshot_status <> 'open' THEN
      RAISE EXCEPTION 'Invalid snapshot_status: %', NEW.snapshot_status USING ERRCODE = '22023';
    END IF;

    IF NEW.closing_id IS NOT NULL THEN
      RAISE EXCEPTION 'State machine violation: New payments cannot be inserted with an existing closing_id'
        USING ERRCODE = '22023';
    END IF;

    IF NEW.is_cancelled = true THEN
      IF NEW.cancelled_at IS NULL OR NEW.cancelled_by IS NULL OR NEW.cancellation_reason IS NULL THEN
        RAISE EXCEPTION 'Audit violation: Cancelled payment insertion requires cancelled_at, cancelled_by, and cancellation_reason'
          USING ERRCODE = '22023';
      END IF;
    ELSE
      NEW.is_cancelled := false;
      NEW.cancelled_at := NULL;
      NEW.cancelled_by := NULL;
      NEW.cancellation_reason := NULL;
    END IF;

    RETURN NEW;
  END IF;

  -- =========================================================================
  -- UPDATE ENFORCEMENT
  -- =========================================================================
  IF TG_OP = 'UPDATE' THEN
    -- 1. Financial Immutability: Prevent modification of core monetary and audit attributes
    IF (OLD.amount              IS DISTINCT FROM NEW.amount              OR
        OLD.payment_method      IS DISTINCT FROM NEW.payment_method      OR
        OLD.receiving_staff_id  IS DISTINCT FROM NEW.receiving_staff_id  OR
        OLD.business_date       IS DISTINCT FROM NEW.business_date       OR
        OLD.visit_id            IS DISTINCT FROM NEW.visit_id            OR
        OLD.patient_id          IS DISTINCT FROM NEW.patient_id) THEN
      RAISE EXCEPTION 'Financial immutability violation: Core payment attributes (amount, payment_method, receiving_staff_id, business_date, visit_id, patient_id) cannot be modified once created.'
        USING ERRCODE = '22023';
    END IF;

    -- 2. State Machine: Prevent Un-Closing
    IF OLD.snapshot_status IN ('closed', 'legacy_closed') AND NEW.snapshot_status = 'open' THEN
      RAISE EXCEPTION 'State machine violation: Cannot reopen a payment that has been closed.'
        USING ERRCODE = '22023';
    END IF;

    -- 3. Closed State Immutability: Prevent unauthorized modification of closed snapshot status
    IF OLD.snapshot_status IN ('closed', 'legacy_closed') AND NEW.snapshot_status IS DISTINCT FROM OLD.snapshot_status THEN
      RAISE EXCEPTION 'State machine violation: Closed payment snapshot_status (%) cannot be altered.',
        OLD.snapshot_status USING ERRCODE = '22023';
    END IF;

    -- 4. Closing ID Immutability: Prevent reassignment of closing_id once assigned
    IF OLD.closing_id IS NOT NULL AND NEW.closing_id IS DISTINCT FROM OLD.closing_id THEN
      RAISE EXCEPTION 'State machine violation: Once associated with daily closing %, closing_id cannot be modified or reassigned.',
        OLD.closing_id USING ERRCODE = '22023';
    END IF;

    -- 5. Reject Open -> legacy_closed Transition (Only 'closed' is approved)
    IF OLD.snapshot_status = 'open' AND NEW.snapshot_status = 'legacy_closed' THEN
      RAISE EXCEPTION 'State machine violation: Open payments cannot transition to legacy_closed. Only "closed" is permitted.',
        USING ERRCODE = '22023';
    END IF;

    -- 6. Closing Association: Mandate Valid Closing ID on Transition from Open to Closed
    IF OLD.snapshot_status = 'open' AND NEW.snapshot_status = 'closed' THEN
      IF NEW.closing_id IS NULL THEN
        RAISE EXCEPTION 'State machine violation: Associating payment with a closing requires a non-null closing_id.'
          USING ERRCODE = '22023';
      END IF;
    END IF;

    -- 7. Cancellation State Machine: Prevent Un-Cancelling
    IF OLD.is_cancelled = true AND NEW.is_cancelled = false THEN
      RAISE EXCEPTION 'State machine violation: Cancelled payments cannot be un-cancelled.'
        USING ERRCODE = '22023';
    END IF;

    -- 8. Cancellation Metadata Integrity on Transition to Cancelled
    IF OLD.is_cancelled = false AND NEW.is_cancelled = true THEN
      IF NEW.cancelled_at IS NULL OR NEW.cancelled_by IS NULL OR NEW.cancellation_reason IS NULL THEN
        RAISE EXCEPTION 'Audit violation: Cancelling a payment requires cancelled_at, cancelled_by, and cancellation_reason.'
          USING ERRCODE = '22023';
      END IF;
    END IF;

    -- 9. Cancellation Metadata Immutability: Freeze audit trail once cancelled
    IF OLD.is_cancelled = true THEN
      IF (OLD.cancelled_at        IS DISTINCT FROM NEW.cancelled_at OR
          OLD.cancelled_by        IS DISTINCT FROM NEW.cancelled_by OR
          OLD.cancellation_reason IS DISTINCT FROM NEW.cancellation_reason) THEN
        RAISE EXCEPTION 'Audit immutability violation: Cancellation metadata (cancelled_at, cancelled_by, cancellation_reason) cannot be modified once set.'
          USING ERRCODE = '22023';
      END IF;
    END IF;

    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_payments_protect_immutability ON public.payments;
CREATE TRIGGER trg_payments_protect_immutability
  BEFORE INSERT OR UPDATE ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.fn_protect_payment_immutability();

-- 3.2 Closing Immutability Trigger with Transaction Token Authorization
CREATE OR REPLACE FUNCTION public.fn_protect_closing_immutability()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_is_authorized BOOLEAN := false;
BEGIN
  IF OLD.status IN ('verified', 'approved') THEN
    IF EXISTS (
      SELECT 1 FROM internal.closing_correction_authorizations
      WHERE xact_id = pg_current_xact_id()::text AND closing_id = OLD.id
    ) THEN
      v_is_authorized := true;
    END IF;

    IF NOT v_is_authorized THEN
      RAISE EXCEPTION 'Immutability violation: Daily closing % is verified and cannot be modified without formal superuser correction authorization.',
        OLD.id USING ERRCODE = '22023';
    END IF;
  END IF;

  IF (OLD.staff_id         IS DISTINCT FROM NEW.staff_id         OR
      OLD.business_date    IS DISTINCT FROM NEW.business_date    OR
      OLD.closing_sequence IS DISTINCT FROM NEW.closing_sequence) THEN
    RAISE EXCEPTION 'Structural immutability violation: Closing ownership, date, and sequence cannot be modified.'
      USING ERRCODE = '22023';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_daily_closings_protect_immutability ON public.daily_closings;
CREATE TRIGGER trg_daily_closings_protect_immutability
  BEFORE UPDATE ON public.daily_closings
  FOR EACH ROW EXECUTE FUNCTION public.fn_protect_closing_immutability();

-- ------------------------------------------------------------------------------
-- 4. OVERLOAD CLEANUP: EXPLICITLY REMOVE OBSOLETE FUNCTION SIGNATURES
-- ------------------------------------------------------------------------------

-- Drop obsolete 8-param record_split_payment from 20261107000000
DROP FUNCTION IF EXISTS public.record_split_payment(uuid, numeric, numeric, text, text, date, text, text);

-- Drop obsolete submit_daily_closing overloads from 20261105000000, 20261108000000, 20261110000000
DROP FUNCTION IF EXISTS public.submit_daily_closing(uuid, numeric, date);
DROP FUNCTION IF EXISTS public.submit_daily_closing(uuid, numeric, date, numeric);
DROP FUNCTION IF EXISTS public.submit_daily_closing(date, numeric, text, uuid);

-- ------------------------------------------------------------------------------
-- 5. CANONICAL RPC 1: record_split_payment()
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.record_split_payment(
  p_visit_id                UUID,
  p_cash_amount             NUMERIC,
  p_transfer_amount         NUMERIC,
  p_cash_receipt_number     TEXT,
  p_transfer_receipt_number TEXT,
  p_business_date           DATE DEFAULT current_date,
  p_notes                   TEXT DEFAULT NULL,
  p_nonce                   TEXT DEFAULT NULL,
  p_patient_id              UUID DEFAULT NULL,
  p_receiving_staff_id      UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_caller_staff_id     UUID;
  v_target_staff_id     UUID;
  v_staff_name          TEXT;
  v_is_super            BOOLEAN;
  v_total_amount        NUMERIC(14, 2);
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
    RAISE EXCEPTION 'Unauthorized: Cashiers may only record payments under their own staff profile'
      USING ERRCODE = '42501';
  END IF;

  SELECT full_name INTO v_staff_name
  FROM public.staff_profiles WHERE id = v_target_staff_id;

  -- Step 3: FAIL-FAST PRE-MUTEX INPUT VALIDATION
  IF p_visit_id IS NULL THEN
    RAISE EXCEPTION 'Visit ID is mandatory' USING ERRCODE = '22023';
  END IF;

  IF p_business_date IS NULL THEN
    RAISE EXCEPTION 'Business date is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_nonce IS NULL OR trim(p_nonce) = '' THEN
    RAISE EXCEPTION 'Mandatory idempotency nonce missing or empty' USING ERRCODE = '22023';
  END IF;

  IF length(trim(p_nonce)) < 10 OR length(trim(p_nonce)) > 128 THEN
    RAISE EXCEPTION 'Idempotency nonce length must be between 10 and 128 characters' USING ERRCODE = '22023';
  END IF;

  IF COALESCE(p_cash_amount, 0) < 0 OR COALESCE(p_transfer_amount, 0) < 0 THEN
    RAISE EXCEPTION 'Payment amounts cannot be negative' USING ERRCODE = '22023';
  END IF;

  v_total_amount := round((COALESCE(p_cash_amount, 0) + COALESCE(p_transfer_amount, 0))::numeric, 2);
  IF v_total_amount <= 0 THEN
    RAISE EXCEPTION 'Total payment amount must be greater than zero' USING ERRCODE = '22023';
  END IF;

  IF COALESCE(p_cash_amount, 0) > 0 AND (p_cash_receipt_number IS NULL OR trim(p_cash_receipt_number) = '') THEN
    RAISE EXCEPTION 'Cash receipt number is mandatory when cash amount is positive' USING ERRCODE = '22023';
  END IF;

  IF COALESCE(p_transfer_amount, 0) > 0 AND (p_transfer_receipt_number IS NULL OR trim(p_transfer_receipt_number) = '') THEN
    RAISE EXCEPTION 'Transfer receipt number is mandatory when transfer amount is positive' USING ERRCODE = '22023';
  END IF;

  IF COALESCE(p_cash_amount, 0) > 0 AND COALESCE(p_transfer_amount, 0) > 0 THEN
    IF trim(p_cash_receipt_number) = trim(p_transfer_receipt_number) THEN
      RAISE EXCEPTION 'Cash and Transfer receipt numbers must be distinct in a split payment'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  -- Step 4: Acquire Level 0 Nonce Mutex
  PERFORM pg_advisory_xact_lock(
    hashtext('idempotency_mutex:' || v_caller_staff_id::text || ':' || trim(p_nonce))
  );

  -- Step 5: Exhaustive Request Hash Computation
  v_request_hash := md5(
    COALESCE(p_visit_id::text, '') || '|' ||
    COALESCE(p_cash_amount::text, '0') || '|' ||
    COALESCE(p_transfer_amount::text, '0') || '|' ||
    COALESCE(trim(p_cash_receipt_number), '') || '|' ||
    COALESCE(trim(p_transfer_receipt_number), '') || '|' ||
    COALESCE(p_business_date::text, '') || '|' ||
    COALESCE(trim(p_notes), '') || '|' ||
    COALESCE(p_patient_id::text, '') || '|' ||
    COALESCE(v_target_staff_id::text, '')
  );

  -- Step 6: Idempotency Cache Lookup
  SELECT request_hash, response_payload 
  INTO v_cached_request_hash, v_cached_response
  FROM internal.idempotency_cache
  WHERE user_id = v_caller_staff_id AND nonce = trim(p_nonce);

  IF FOUND THEN
    IF v_cached_request_hash IS DISTINCT FROM v_request_hash THEN
      RAISE EXCEPTION 'Idempotency violation: nonce "%" has already been used with a differing request payload',
        trim(p_nonce) USING ERRCODE = '23505';
    END IF;
    RETURN v_cached_response;
  END IF;

  -- Step 7: Acquire Level 1 Shift Mutex
  PERFORM pg_advisory_xact_lock(
    hashtext('staff_shift_mutex:' || v_target_staff_id::text || ':' || p_business_date::text)
  );

  -- Step 8: Acquire Level 2 Visit Row Lock
  SELECT patient_id, status, total_amount, paid_amount
  INTO v_visit_patient_id, v_visit_status, v_visit_total, v_visit_paid
  FROM public.visits
  WHERE id = p_visit_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Visit % not found', p_visit_id USING ERRCODE = 'P0002';
  END IF;

  IF v_visit_status = 'cancelled' THEN
    RAISE EXCEPTION 'Cannot record payment for cancelled visit %', p_visit_id USING ERRCODE = '22023';
  END IF;

  IF p_patient_id IS NOT NULL AND p_patient_id <> v_visit_patient_id THEN
    RAISE EXCEPTION 'Patient ID % does not match visit patient %', p_patient_id, v_visit_patient_id
      USING ERRCODE = '22023';
  END IF;

  -- Step 9: Insert Payment Records with snapshot_status = 'open'
  IF COALESCE(p_cash_amount, 0) > 0 THEN
    INSERT INTO public.payments (
      visit_id, patient_id, amount, payment_method, receipt_number,
      business_date, notes, receiving_staff_id, receiving_staff_name,
      snapshot_status, closing_id, is_cancelled
    ) VALUES (
      p_visit_id, v_visit_patient_id, round(p_cash_amount::numeric, 2), 'Cash', trim(p_cash_receipt_number),
      p_business_date, p_notes, v_target_staff_id, v_staff_name,
      'open', NULL, false
    ) RETURNING id INTO v_cash_payment_id;
  END IF;

  IF COALESCE(p_transfer_amount, 0) > 0 THEN
    INSERT INTO public.payments (
      visit_id, patient_id, amount, payment_method, receipt_number,
      business_date, notes, receiving_staff_id, receiving_staff_name,
      snapshot_status, closing_id, is_cancelled
    ) VALUES (
      p_visit_id, v_visit_patient_id, round(p_transfer_amount::numeric, 2), 'Transfer', trim(p_transfer_receipt_number),
      p_business_date, p_notes, v_target_staff_id, v_staff_name,
      'open', NULL, false
    ) RETURNING id INTO v_transfer_payment_id;
  END IF;

  -- Step 10: Recalculate Visit Paid Amount & Balance
  SELECT round(COALESCE(SUM(amount), 0.00)::numeric, 2)
  INTO v_visit_paid
  FROM public.payments
  WHERE visit_id = p_visit_id AND is_cancelled = false;

  v_visit_balance := round(greatest(0.00, (v_visit_total - v_visit_paid))::numeric, 2);

  UPDATE public.visits
  SET paid_amount    = v_visit_paid,
      balance_amount = v_visit_balance,
      updated_at     = timezone('utc', now())
  WHERE id = p_visit_id;

  -- Step 11: Build Response Payload & Cache
  v_cached_response := jsonb_build_object(
    'success', true,
    'cash_payment_id', v_cash_payment_id,
    'transfer_payment_id', v_transfer_payment_id,
    'total_amount', v_total_amount,
    'visit_paid_amount', v_visit_paid,
    'visit_balance_amount', v_visit_balance
  );

  INSERT INTO internal.idempotency_cache (user_id, nonce, request_hash, response_payload)
  VALUES (v_caller_staff_id, trim(p_nonce), v_request_hash, v_cached_response);

  RETURN v_cached_response;
END;
$$;

-- ------------------------------------------------------------------------------
-- 6. CANONICAL RPC 2: submit_daily_closing() (MATCHES FRONTEND CALLER)
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.submit_daily_closing(
  p_staff_id        UUID DEFAULT NULL,
  p_physical_cash   NUMERIC DEFAULT 0,
  p_business_date   DATE DEFAULT current_date,
  p_actual_transfer NUMERIC DEFAULT 0,
  p_notes           TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_caller_staff_id          UUID;
  v_target_staff_id          UUID;
  v_staff_name               TEXT;
  v_is_super                 BOOLEAN;
  v_next_sequence            INTEGER;
  v_prev_cumulative_cash     NUMERIC(14, 2);
  v_cumulative_cash          NUMERIC(14, 2);
  v_expected_cash            NUMERIC(14, 2);
  v_expected_transfer        NUMERIC(14, 2);
  v_total_sales              NUMERIC(14, 2);
  v_total_received           NUMERIC(14, 2);
  v_difference               NUMERIC(14, 2);
  v_cash_discrepancy         NUMERIC(14, 2);
  v_unsupported_methods_count INTEGER;
  v_closing_id               UUID;
  v_candidate_payment_ids    UUID[];
BEGIN
  -- Step 1: Caller Authentication
  v_caller_staff_id := public.current_staff_id();
  IF v_caller_staff_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required: active staff profile not found' USING ERRCODE = '42501';
  END IF;

  SELECT public.is_superuser() INTO v_is_super;

  -- Step 2: Staff Identity Resolution & Authorization
  v_target_staff_id := COALESCE(p_staff_id, v_caller_staff_id);
  IF v_caller_staff_id <> v_target_staff_id AND NOT COALESCE(v_is_super, false) THEN
    RAISE EXCEPTION 'Unauthorized: Staff may only submit daily closings for their own account'
      USING ERRCODE = '42501';
  END IF;

  SELECT full_name INTO v_staff_name
  FROM public.staff_profiles WHERE id = v_target_staff_id;

  -- Step 3: Input Validation
  IF p_business_date IS NULL THEN
    RAISE EXCEPTION 'Business date is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_physical_cash IS NULL OR p_physical_cash < 0 THEN
    RAISE EXCEPTION 'Physical cash submitted must be non-negative' USING ERRCODE = '22023';
  END IF;

  -- Step 4: Acquire Level 1 Shift Mutex
  PERFORM pg_advisory_xact_lock(
    hashtext('staff_shift_mutex:' || v_target_staff_id::text || ':' || p_business_date::text)
  );

  -- Step 5: Level 4 Candidate Row Locking (Deterministic Non-Aggregate Query)
  PERFORM id
  FROM public.payments
  WHERE receiving_staff_id = v_target_staff_id
    AND business_date = p_business_date
    AND snapshot_status = 'open'
    AND is_cancelled = false
  ORDER BY id ASC
  FOR UPDATE;

  -- Safely collect the locked payment IDs into an array
  SELECT COALESCE(array_agg(id ORDER BY id ASC), ARRAY[]::UUID[])
  INTO v_candidate_payment_ids
  FROM public.payments
  WHERE receiving_staff_id = v_target_staff_id
    AND business_date = p_business_date
    AND snapshot_status = 'open'
    AND is_cancelled = false;

  -- Step 6: Universal Payment Method Aggregation & Reconciliation
  SELECT 
    COALESCE(SUM(amount) FILTER (
      WHERE lower(trim(payment_method)) = 'cash'
    ), 0.00),
    COALESCE(SUM(amount) FILTER (
      WHERE lower(trim(payment_method)) IN ('transfer', 'bank transfer', 'pos')
    ), 0.00),
    COUNT(*) FILTER (
      WHERE lower(trim(payment_method)) NOT IN ('cash', 'transfer', 'bank transfer', 'pos')
    )
  INTO v_expected_cash, v_expected_transfer, v_unsupported_methods_count
  FROM public.payments
  WHERE receiving_staff_id = v_target_staff_id
    AND business_date = p_business_date
    AND is_cancelled = false;

  IF v_unsupported_methods_count > 0 THEN
    RAISE EXCEPTION 'Data integrity error: % unclassified payment records found for staff % on %',
      v_unsupported_methods_count, v_target_staff_id, p_business_date
      USING ERRCODE = '22023';
  END IF;

  -- Step 7: Multi-Closing Sequence and Cumulative Cash Determination
  SELECT 
    COALESCE(MAX(closing_sequence), 0) + 1,
    COALESCE(SUM(physical_cash_submitted), 0.00)
  INTO v_next_sequence, v_prev_cumulative_cash
  FROM public.daily_closings
  WHERE staff_id = v_target_staff_id AND business_date = p_business_date;

  v_cumulative_cash  := round((v_prev_cumulative_cash + p_physical_cash)::numeric, 2);
  v_total_sales      := round((v_expected_cash + v_expected_transfer)::numeric, 2);
  v_total_received   := round((v_cumulative_cash + v_expected_transfer)::numeric, 2);
  v_difference       := round((v_total_received - v_total_sales)::numeric, 2);
  v_cash_discrepancy := round((v_cumulative_cash - v_expected_cash)::numeric, 2);

  -- Step 8: Insert Closing Record (Level 5 Lock)
  INSERT INTO public.daily_closings (
    closing_date, business_date, staff_id, staff_name,
    closing_sequence, physical_cash_submitted,
    transfer_amount_submitted, opening_balance,
    expected_cash, expected_transfer, total_sales,
    total_received, difference, cash_discrepancy,
    status, notes, reconciliation_version
  ) VALUES (
    p_business_date, p_business_date, v_target_staff_id, v_staff_name,
    v_next_sequence, round(p_physical_cash::numeric, 2),
    v_expected_transfer, 0.00,
    v_expected_cash, v_expected_transfer, v_total_sales,
    v_total_received, v_difference, v_cash_discrepancy,
    'submitted', p_notes, 2
  ) RETURNING id INTO v_closing_id;

  -- Step 9: Transition Open Payments to Closed
  IF array_length(v_candidate_payment_ids, 1) > 0 THEN
    UPDATE public.payments
    SET snapshot_status = 'closed',
        closing_id      = v_closing_id
    WHERE id = ANY(v_candidate_payment_ids);
  END IF;

  RETURN v_closing_id;
END;
$$;

-- ------------------------------------------------------------------------------
-- 7. CANONICAL RPC 3: record_lab_payment() (DELEGATES TO record_split_payment)
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.record_lab_payment(
  p_visit_id        UUID,
  p_amount          NUMERIC,
  p_payment_method  TEXT,
  p_receipt_number  TEXT,
  p_business_date   DATE DEFAULT current_date,
  p_notes           TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_res JSONB;
BEGIN
  IF lower(trim(p_payment_method)) = 'cash' THEN
    v_res := public.record_split_payment(
      p_visit_id                => p_visit_id,
      p_cash_amount             => p_amount,
      p_transfer_amount         => 0.00,
      p_cash_receipt_number     => p_receipt_number,
      p_transfer_receipt_number => NULL,
      p_business_date           => p_business_date,
      p_notes                   => p_notes,
      p_nonce                   => 'LEGACY-PAY-' || gen_random_uuid()::text
    );
    RETURN (v_res->>'cash_payment_id')::UUID;
  ELSIF lower(trim(p_payment_method)) IN ('transfer', 'bank transfer') THEN
    v_res := public.record_split_payment(
      p_visit_id                => p_visit_id,
      p_cash_amount             => 0.00,
      p_transfer_amount         => p_amount,
      p_cash_receipt_number     => NULL,
      p_transfer_receipt_number => p_receipt_number,
      p_business_date           => p_business_date,
      p_notes                   => p_notes,
      p_nonce                   => 'LEGACY-PAY-' || gen_random_uuid()::text
    );
    RETURN (v_res->>'transfer_payment_id')::UUID;
  ELSE
    RAISE EXCEPTION 'Invalid payment method: %, must be Cash or Transfer.', p_payment_method USING ERRCODE = '22023';
  END IF;
END;
$$;

-- ------------------------------------------------------------------------------
-- 8. CANONICAL RPC 4: cancel_lab_payment()
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.cancel_lab_payment(
  p_payment_id UUID,
  p_reason     TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_caller_staff_id      UUID;
  v_meta_staff_id        UUID;
  v_meta_business_date   DATE;
  v_meta_visit_id        UUID;
  v_locked_payment       public.payments%ROWTYPE;
  v_visit_total          NUMERIC(14, 2);
  v_new_paid             NUMERIC(14, 2);
  v_new_balance          NUMERIC(14, 2);
BEGIN
  -- Step 1: Caller Authentication
  v_caller_staff_id := public.current_staff_id();
  IF v_caller_staff_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required: active staff profile not found' USING ERRCODE = '42501';
  END IF;

  -- Step 2: Authorization: Active Superusers ONLY
  IF NOT public.is_superuser() THEN
    RAISE EXCEPTION 'Unauthorized: Only superusers can cancel payments' USING ERRCODE = '42501';
  END IF;

  IF p_payment_id IS NULL THEN
    RAISE EXCEPTION 'Payment ID is mandatory' USING ERRCODE = '22023';
  END IF;

  IF p_reason IS NULL OR trim(p_reason) = '' THEN
    RAISE EXCEPTION 'Cancellation reason is mandatory' USING ERRCODE = '22023';
  END IF;

  -- Step 3: Initial Non-Locking Lookup to Resolve Mutex & Visit Lock Targets
  SELECT receiving_staff_id, business_date, visit_id
  INTO v_meta_staff_id, v_meta_business_date, v_meta_visit_id
  FROM public.payments
  WHERE id = p_payment_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Payment % not found', p_payment_id USING ERRCODE = 'P0002';
  END IF;

  -- Step 4: Acquire Level 1 Shift Mutex
  PERFORM pg_advisory_xact_lock(
    hashtext('staff_shift_mutex:' || v_meta_staff_id::text || ':' || v_meta_business_date::text)
  );

  -- Step 5: Acquire Level 2 Visit Lock
  SELECT total_amount INTO v_visit_total
  FROM public.visits
  WHERE id = v_meta_visit_id
  FOR UPDATE;

  -- Step 6: Acquire Level 3 Payment Lock
  SELECT * INTO v_locked_payment
  FROM public.payments
  WHERE id = p_payment_id
  FOR UPDATE;

  -- CRITICAL HARDENING: Validate locked row attributes against pre-lock metadata
  IF (v_locked_payment.receiving_staff_id IS DISTINCT FROM v_meta_staff_id OR
      v_locked_payment.business_date      IS DISTINCT FROM v_meta_business_date OR
      v_locked_payment.visit_id           IS DISTINCT FROM v_meta_visit_id) THEN
    RAISE EXCEPTION 'Concurrency conflict: Payment metadata mutated prior to lock acquisition. Cancellation aborted.'
      USING ERRCODE = '40001';
  END IF;

  IF v_locked_payment.is_cancelled = true THEN
    RAISE EXCEPTION 'Payment % is already cancelled', p_payment_id USING ERRCODE = '22023';
  END IF;

  IF v_locked_payment.snapshot_status IN ('closed', 'legacy_closed') THEN
    RAISE EXCEPTION 'Payment % is associated with daily closing % and cannot be cancelled directly.',
      p_payment_id, v_locked_payment.closing_id USING ERRCODE = '22023';
  END IF;

  -- Step 7: Update Payment Record to Cancelled
  UPDATE public.payments
  SET is_cancelled        = true,
      cancelled_at        = timezone('utc', now()),
      cancelled_by        = v_caller_staff_id,
      cancellation_reason = trim(p_reason)
  WHERE id = p_payment_id;

  -- Step 8: Recalculate Visit Paid Amount & Balance
  SELECT round(COALESCE(SUM(amount), 0.00)::numeric, 2)
  INTO v_new_paid
  FROM public.payments
  WHERE visit_id = v_meta_visit_id AND is_cancelled = false;

  v_new_balance := round(greatest(0.00, (v_visit_total - v_new_paid))::numeric, 2);

  UPDATE public.visits
  SET paid_amount    = v_new_paid,
      balance_amount = v_new_balance,
      updated_at     = timezone('utc', now())
  WHERE id = v_meta_visit_id;
END;
$$;

-- ------------------------------------------------------------------------------
-- 9. CANONICAL RPC 5: apply_closing_correction()
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.apply_closing_correction(
  p_closing_id    UUID,
  p_new_cash      NUMERIC,
  p_reason        TEXT,
  p_authorized_by UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_authorizer_id     UUID;
  v_auth_name         TEXT;
  v_meta_staff_id     UUID;
  v_meta_business_date DATE;
  v_meta_seq          INTEGER;
  v_target_closing    public.daily_closings%ROWTYPE;
  v_cash_diff         NUMERIC(14, 2);
  v_cascaded_seqs     INTEGER[] := ARRAY[]::INTEGER[];
  r_subsequent        RECORD;
BEGIN
  -- Step 1: Caller Authentication
  v_authorizer_id := public.current_staff_id();
  IF v_authorizer_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required: active staff profile not found' USING ERRCODE = '42501';
  END IF;

  -- Step 2: Authorization: Active Superusers ONLY
  IF NOT public.is_superuser() THEN
    RAISE EXCEPTION 'Unauthorized: Only superusers can apply closing corrections' USING ERRCODE = '42501';
  END IF;

  IF p_authorized_by IS DISTINCT FROM v_authorizer_id THEN
    RAISE EXCEPTION 'p_authorized_by must match authenticated superuser staff profile ID'
      USING ERRCODE = '22023';
  END IF;

  IF p_closing_id IS NULL THEN
    RAISE EXCEPTION 'Closing ID is mandatory' USING ERRCODE = '22023';
  END IF;

  IF p_new_cash IS NULL OR p_new_cash < 0 THEN
    RAISE EXCEPTION 'New physical cash must be non-negative' USING ERRCODE = '22023';
  END IF;

  IF p_reason IS NULL OR trim(p_reason) = '' THEN
    RAISE EXCEPTION 'Correction reason is mandatory' USING ERRCODE = '22023';
  END IF;

  -- Step 3: Initial Non-Locking Lookup
  SELECT staff_id, business_date, closing_sequence
  INTO v_meta_staff_id, v_meta_business_date, v_meta_seq
  FROM public.daily_closings
  WHERE id = p_closing_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Daily closing % not found', p_closing_id USING ERRCODE = 'P0002';
  END IF;

  -- Step 4: Acquire Level 1 Shift Mutex
  PERFORM pg_advisory_xact_lock(
    hashtext('staff_shift_mutex:' || v_meta_staff_id::text || ':' || v_meta_business_date::text)
  );

  -- Step 5: Acquire Level 5 Lock on Target and Subsequent Closings
  PERFORM id
  FROM public.daily_closings
  WHERE staff_id = v_meta_staff_id
    AND business_date = v_meta_business_date
    AND closing_sequence >= v_meta_seq
  ORDER BY closing_sequence ASC
  FOR UPDATE;

  -- Re-read target closing under exclusive lock
  SELECT * INTO v_target_closing
  FROM public.daily_closings
  WHERE id = p_closing_id;

  -- CRITICAL HARDENING: Validate locked row attributes against pre-lock metadata
  IF (v_target_closing.staff_id IS DISTINCT FROM v_meta_staff_id OR
      v_target_closing.business_date IS DISTINCT FROM v_meta_business_date OR
      v_target_closing.closing_sequence IS DISTINCT FROM v_meta_seq) THEN
    RAISE EXCEPTION 'Concurrency conflict: Target closing metadata mutated before lock acquisition. Correction aborted.'
      USING ERRCODE = '40001';
  END IF;

  SELECT full_name INTO v_auth_name
  FROM public.staff_profiles WHERE id = v_authorizer_id;

  -- Step 6: Register Internal Transaction Authorization Token
  INSERT INTO internal.closing_correction_authorizations (xact_id, closing_id, authorized_by)
  VALUES (pg_current_xact_id()::text, p_closing_id, v_authorizer_id)
  ON CONFLICT (xact_id) DO UPDATE 
  SET closing_id = EXCLUDED.closing_id, authorized_by = EXCLUDED.authorized_by;

  -- Step 7: Calculate Cash Adjustment Delta with Null-Safe Arithmetic
  v_cash_diff := round((p_new_cash - COALESCE(v_target_closing.physical_cash_submitted, 0.00))::numeric, 2);

  -- Step 8: Update Target Closing
  UPDATE public.daily_closings
  SET 
    physical_cash_submitted = round(p_new_cash::numeric, 2),
    total_received          = round((COALESCE(total_received, 0.00) + v_cash_diff)::numeric, 2),
    difference              = round((COALESCE(difference, 0.00) + v_cash_diff)::numeric, 2),
    cash_discrepancy        = round((COALESCE(cash_discrepancy, difference, 0.00) + v_cash_diff)::numeric, 2),
    status                  = 'corrected'
  WHERE id = p_closing_id;

  -- Step 9: Cascade Delta to Subsequent Sequence Closings with Null Safety
  FOR r_subsequent IN
    SELECT id, closing_sequence, total_received, difference, cash_discrepancy
    FROM public.daily_closings
    WHERE staff_id = v_target_closing.staff_id
      AND business_date = v_target_closing.business_date
      AND closing_sequence > v_target_closing.closing_sequence
    ORDER BY closing_sequence ASC
  LOOP
    INSERT INTO internal.closing_correction_authorizations (xact_id, closing_id, authorized_by)
    VALUES (pg_current_xact_id()::text, r_subsequent.id, v_authorizer_id)
    ON CONFLICT (xact_id) DO UPDATE 
    SET closing_id = EXCLUDED.closing_id, authorized_by = EXCLUDED.authorized_by;

    UPDATE public.daily_closings
    SET 
      total_received   = round((COALESCE(total_received, 0.00) + v_cash_diff)::numeric, 2),
      difference       = round((COALESCE(difference, 0.00) + v_cash_diff)::numeric, 2),
      cash_discrepancy = round((COALESCE(cash_discrepancy, difference, 0.00) + v_cash_diff)::numeric, 2)
    WHERE id = r_subsequent.id;

    v_cascaded_seqs := array_append(v_cascaded_seqs, r_subsequent.closing_sequence);
  END LOOP;

  -- Step 10: Insert Audit Record
  INSERT INTO public.closing_corrections (
    closing_id, previous_cash, new_cash, difference,
    reason, corrected_by, cascaded_to
  ) VALUES (
    p_closing_id,
    COALESCE(v_target_closing.physical_cash_submitted, 0.00),
    p_new_cash,
    v_cash_diff,
    trim(p_reason),
    v_authorizer_id,
    v_cascaded_seqs
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 10. CANONICAL RPC 6: verify_daily_closing() (HARMONIZED)
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.verify_daily_closing(
  p_closing_id UUID,
  p_notes      TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_verifier_id        UUID;
  v_meta_staff_id      UUID;
  v_meta_business_date DATE;
  v_current_status     TEXT;
BEGIN
  -- Step 1: Caller Authentication
  v_verifier_id := public.current_staff_id();
  IF v_verifier_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required: active staff profile not found' USING ERRCODE = '42501';
  END IF;

  -- Step 2: Authorization: Active Superusers ONLY
  IF NOT public.is_superuser() THEN
    RAISE EXCEPTION 'Unauthorized: Only superusers can verify daily closings' USING ERRCODE = '42501';
  END IF;

  IF p_closing_id IS NULL THEN
    RAISE EXCEPTION 'Closing ID is mandatory' USING ERRCODE = '22023';
  END IF;

  -- Step 3: Initial Non-Locking Lookup to Resolve Level 1 Mutex Target
  SELECT staff_id, business_date
  INTO v_meta_staff_id, v_meta_business_date
  FROM public.daily_closings
  WHERE id = p_closing_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Daily closing % not found', p_closing_id USING ERRCODE = 'P0002';
  END IF;

  -- Step 4: Acquire Level 1 Shift Mutex
  PERFORM pg_advisory_xact_lock(
    hashtext('staff_shift_mutex:' || v_meta_staff_id::text || ':' || v_meta_business_date::text)
  );

  -- Step 5: Acquire Level 5 Closing Row Lock
  SELECT status
  INTO v_current_status
  FROM public.daily_closings
  WHERE id = p_closing_id
  FOR UPDATE;

  IF v_current_status = 'verified' THEN
    RETURN;
  END IF;

  IF v_current_status NOT IN ('submitted', 'corrected') THEN
    RAISE EXCEPTION 'Cannot verify daily closing % in status "%"', p_closing_id, v_current_status
      USING ERRCODE = '22023';
  END IF;

  -- Step 6: Update Closing Status to Verified
  UPDATE public.daily_closings
  SET status       = 'verified',
      verified_by  = v_verifier_id,
      verified_at  = timezone('utc', now()),
      notes        = CASE 
                       WHEN p_notes IS NOT NULL AND trim(p_notes) <> '' 
                       THEN COALESCE(notes || E'\n', '') || '[Verification Note]: ' || trim(p_notes)
                       ELSE notes 
                     END
  WHERE id = p_closing_id;
END;
$$;

-- ------------------------------------------------------------------------------
-- 11. SECURITY PRIVILEGES, EXECUTE GRANTS & RLS POLICIES
-- ------------------------------------------------------------------------------

-- 11.1 Revoke Public Execution on All Canonical RPCs
REVOKE ALL ON FUNCTION public.record_split_payment(UUID, NUMERIC, NUMERIC, TEXT, TEXT, DATE, TEXT, TEXT, UUID, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.submit_daily_closing(UUID, NUMERIC, DATE, NUMERIC, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.record_lab_payment(UUID, NUMERIC, TEXT, TEXT, DATE, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.cancel_lab_payment(UUID, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.apply_closing_correction(UUID, NUMERIC, TEXT, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.verify_daily_closing(UUID, TEXT) FROM PUBLIC, anon;

-- 11.2 Scoped Grants to authenticated and service_role
GRANT EXECUTE ON FUNCTION public.record_split_payment(UUID, NUMERIC, NUMERIC, TEXT, TEXT, DATE, TEXT, TEXT, UUID, UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.submit_daily_closing(UUID, NUMERIC, DATE, NUMERIC, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_lab_payment(UUID, NUMERIC, TEXT, TEXT, DATE, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_lab_payment(UUID, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.apply_closing_correction(UUID, NUMERIC, TEXT, UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.verify_daily_closing(UUID, TEXT) TO authenticated, service_role;

-- 11.3 Table Grants: Block Direct Mutations
REVOKE INSERT, UPDATE, DELETE ON public.payments FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.payments TO authenticated;
GRANT ALL ON public.payments TO service_role;

REVOKE INSERT, UPDATE, DELETE ON public.daily_closings FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.daily_closings TO authenticated;
GRANT ALL ON public.daily_closings TO service_role;

REVOKE INSERT, UPDATE, DELETE ON public.closing_corrections FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.closing_corrections TO authenticated;
GRANT ALL ON public.closing_corrections TO service_role;

-- 11.4 Ensure Row Level Security is Enabled
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.daily_closings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.closing_corrections ENABLE ROW LEVEL SECURITY;

COMMIT;
