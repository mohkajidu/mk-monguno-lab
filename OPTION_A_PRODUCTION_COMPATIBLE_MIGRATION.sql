-- ==============================================================================
-- MIGRATION: OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql
-- DESCRIPTION: MK Monguno Medical Laboratory - Production-Compatible Option A
--              Gross Cashier Ledger Accounting & Multi-Closing Hardening.
-- TARGET:      Supabase PostgreSQL 17.11 (Project: xwgklvagvbszvhfnaayl)
-- STATUS:      Strictly Aligned to Verified Production Schema & Catalog State
-- DATE:        2026-11-05
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. INTERNAL SCHEMA & IDEMPOTENCY / AUTHORIZATION INFRASTRUCTURE
-- ------------------------------------------------------------------------------

CREATE SCHEMA IF NOT EXISTS internal;
REVOKE ALL ON SCHEMA internal FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA internal TO service_role, postgres;

-- 1.1 Idempotency storage table for payment requests
CREATE TABLE IF NOT EXISTS internal.payment_requests (
  nonce         TEXT PRIMARY KEY,
  request_hash  TEXT NOT NULL,
  response      JSONB NOT NULL,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now())
);
REVOKE ALL ON TABLE internal.payment_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE internal.payment_requests TO service_role, postgres;

-- 1.2 Authorization token storage for closing corrections (allows updating approved closings)
CREATE TABLE IF NOT EXISTS internal.closing_correction_authorizations (
  closing_id    UUID NOT NULL REFERENCES public.daily_closings(id) ON DELETE CASCADE,
  authorized_by UUID NOT NULL REFERENCES public.staff_profiles(id) ON DELETE RESTRICT,
  xact_id       TEXT NOT NULL,
  authorized_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),
  PRIMARY KEY (closing_id, xact_id)
);
REVOKE ALL ON TABLE internal.closing_correction_authorizations FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE internal.closing_correction_authorizations TO service_role, postgres;

-- ------------------------------------------------------------------------------
-- 2. SCHEMA EVOLUTION & TABLE UPGRADES (ALIGNED WITH PRODUCTION COLUMNS)
-- ------------------------------------------------------------------------------

-- 2.1 Multi-Closing Enablement on daily_closings: Drop unique constraint
ALTER TABLE public.daily_closings 
  DROP CONSTRAINT IF EXISTS unique_staff_closing_per_day;

CREATE INDEX IF NOT EXISTS idx_closings_staff_date_submitted 
  ON public.daily_closings (staff_id, business_date, submitted_at DESC);

-- 2.2 Upgrade closing_corrections table: Add optional cascaded_to column (UUID[])
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns 
    WHERE table_schema = 'public' AND table_name = 'closing_corrections' AND column_name = 'cascaded_to'
  ) THEN
    ALTER TABLE public.closing_corrections ADD COLUMN cascaded_to UUID[] DEFAULT ARRAY[]::UUID[];
  ELSE
    IF EXISTS (
      SELECT 1 FROM information_schema.columns 
      WHERE table_schema = 'public' AND table_name = 'closing_corrections' 
        AND column_name = 'cascaded_to' AND udt_name = '_int4'
    ) THEN
      ALTER TABLE public.closing_corrections ALTER COLUMN cascaded_to TYPE UUID[] USING cascaded_to::text[]::uuid[];
    END IF;
  END IF;
END $$;

-- 2.3 Upgrade payments table: Add snapshot_status, closing_id, and cancelled_at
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

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns 
    WHERE table_schema = 'public' AND table_name = 'payments' AND column_name = 'cancelled_at'
  ) THEN
    ALTER TABLE public.payments ADD COLUMN cancelled_at TIMESTAMPTZ NULL;
  END IF;
END $$;

-- 2.3.1 Authoritative Historical Payment Linkage Backfill
-- Deterministically link payments that were already closed under the legacy single-closing system
-- to their corresponding historical daily closing.
UPDATE public.payments p
SET snapshot_status = 'legacy_closed',
    closing_id      = dc.id
FROM public.daily_closings dc
WHERE p.receiving_staff_id = dc.staff_id
  AND p.business_date = dc.business_date
  AND p.created_at <= dc.submitted_at
  AND p.closing_id IS NULL;

-- 2.4 Declarative Integrity Constraints on payments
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

-- Production column is named cancelled_reason (not cancellation_reason)
ALTER TABLE public.payments 
  ADD CONSTRAINT chk_payment_cancellation_integrity
  CHECK (
    (is_cancelled = false AND cancelled_at IS NULL AND cancelled_by IS NULL AND cancelled_reason IS NULL) OR
    (is_cancelled = true  AND cancelled_by IS NOT NULL AND cancelled_reason IS NOT NULL)
  );

-- 2.5 Performance and Shift Mutex Locking Indexes
CREATE INDEX IF NOT EXISTS idx_payments_active_shift 
  ON public.payments (receiving_staff_id, business_date, is_cancelled)
  WHERE is_cancelled = false;

CREATE INDEX IF NOT EXISTS idx_payments_shift_reconciliation 
  ON public.payments (receiving_staff_id, business_date, snapshot_status)
  WHERE is_cancelled = false;

-- ------------------------------------------------------------------------------
-- 3. IMMUTABILITY AND STATE MACHINE TRIGGERS
-- ------------------------------------------------------------------------------

-- 3.1 Payment Immutability & State-Machine Trigger
CREATE OR REPLACE FUNCTION public.fn_protect_payment_immutability()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  -- Branch 1: INSERT Validation
  IF TG_OP = 'INSERT' THEN
    IF NEW.snapshot_status IS DISTINCT FROM 'open' THEN
      RAISE EXCEPTION 'State machine violation: New payments must be created with snapshot_status = ''open'''
        USING ERRCODE = '22023';
    END IF;

    IF NEW.closing_id IS NOT NULL THEN
      RAISE EXCEPTION 'State machine violation: New payments cannot be directly linked to a closing_id upon creation'
        USING ERRCODE = '22023';
    END IF;

    IF NEW.is_cancelled = true THEN
      RAISE EXCEPTION 'State machine violation: New payments cannot be directly created in cancelled status'
        USING ERRCODE = '22023';
    END IF;

    RETURN NEW;
  END IF;

  -- Branch 2: UPDATE Validation
  IF TG_OP = 'UPDATE' THEN
    -- Invariant A: Cancelled payments are permanently immutable
    IF OLD.is_cancelled = true THEN
      IF (OLD.amount              IS DISTINCT FROM NEW.amount              OR
          OLD.payment_method      IS DISTINCT FROM NEW.payment_method      OR
          OLD.visit_id            IS DISTINCT FROM NEW.visit_id            OR
          OLD.patient_id          IS DISTINCT FROM NEW.patient_id          OR
          OLD.receiving_staff_id  IS DISTINCT FROM NEW.receiving_staff_id  OR
          OLD.business_date       IS DISTINCT FROM NEW.business_date       OR
          OLD.receipt_number      IS DISTINCT FROM NEW.receipt_number      OR
          OLD.snapshot_status     IS DISTINCT FROM NEW.snapshot_status     OR
          OLD.closing_id          IS DISTINCT FROM NEW.closing_id          OR
          OLD.is_cancelled        IS DISTINCT FROM NEW.is_cancelled        OR
          OLD.cancelled_at        IS DISTINCT FROM NEW.cancelled_at        OR
          OLD.cancelled_by        IS DISTINCT FROM NEW.cancelled_by        OR
          OLD.cancelled_reason    IS DISTINCT FROM NEW.cancelled_reason) THEN
        RAISE EXCEPTION 'Immutability violation: Cancelled payment % cannot be modified.', OLD.id
          USING ERRCODE = '22023';
      END IF;
      RETURN NEW;
    END IF;

    -- Invariant B: Closed payments cannot be reopened
    IF OLD.snapshot_status IN ('closed', 'legacy_closed') AND NEW.snapshot_status = 'open' THEN
      RAISE EXCEPTION 'State machine violation: Closed payment % cannot be reopened to open status.', OLD.id
        USING ERRCODE = '22023';
    END IF;

    -- Invariant C: Financial and structural immutability once created
    IF (OLD.amount             IS DISTINCT FROM NEW.amount             OR
        OLD.payment_method     IS DISTINCT FROM NEW.payment_method     OR
        OLD.visit_id           IS DISTINCT FROM NEW.visit_id           OR
        OLD.patient_id         IS DISTINCT FROM NEW.patient_id         OR
        OLD.receiving_staff_id IS DISTINCT FROM NEW.receiving_staff_id OR
        OLD.business_date      IS DISTINCT FROM NEW.business_date      OR
        OLD.receipt_number     IS DISTINCT FROM NEW.receipt_number) THEN
      RAISE EXCEPTION 'Immutability violation: Core financial attributes of payment % cannot be modified.', OLD.id
        USING ERRCODE = '22023';
    END IF;

    -- Invariant D: Closing link immutability once closed
    IF OLD.snapshot_status IN ('closed', 'legacy_closed') THEN
      IF OLD.closing_id IS DISTINCT FROM NEW.closing_id THEN
        RAISE EXCEPTION 'Immutability violation: Closing link on closed payment % cannot be modified.', OLD.id
          USING ERRCODE = '22023';
      END IF;
    END IF;

    -- Invariant E: Valid snapshot state transitions
    IF OLD.snapshot_status = 'open' AND NEW.snapshot_status = 'legacy_closed' THEN
      RAISE EXCEPTION 'State machine violation: Active payments cannot transition to legacy_closed status.'
        USING ERRCODE = '22023';
    END IF;

    IF OLD.snapshot_status = 'open' AND NEW.snapshot_status = 'closed' THEN
      IF NEW.closing_id IS NULL THEN
        RAISE EXCEPTION 'State machine violation: Closing payment % requires a valid closing_id.', OLD.id
          USING ERRCODE = '22023';
      END IF;
    END IF;

    -- Invariant F: Cancellation audit metadata freezing
    IF OLD.is_cancelled = false AND NEW.is_cancelled = true THEN
      IF NEW.cancelled_by IS NULL OR NEW.cancelled_reason IS NULL OR trim(NEW.cancelled_reason) = '' THEN
        RAISE EXCEPTION 'Cancellation validation error: Payment cancellation requires authorized staff and non-empty reason.'
          USING ERRCODE = '22023';
      END IF;
      IF NEW.cancelled_at IS NULL THEN
        NEW.cancelled_at := timezone('utc', now());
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

-- 3.2 Closing Immutability Trigger (Production Schema Compatible)
CREATE OR REPLACE FUNCTION public.fn_protect_closing_immutability()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_is_authorized BOOLEAN := false;
BEGIN
  -- Permitted production statuses: 'submitted', 'approved', 'investigating', 'corrected'
  IF OLD.status = 'approved' THEN
    IF EXISTS (
      SELECT 1 FROM internal.closing_correction_authorizations
      WHERE xact_id = pg_current_xact_id()::text AND closing_id = OLD.id
    ) THEN
      v_is_authorized := true;
    END IF;

    IF NOT v_is_authorized THEN
      RAISE EXCEPTION 'Immutability violation: Daily closing % is approved and cannot be modified without formal superuser correction authorization.',
        OLD.id USING ERRCODE = '22023';
    END IF;
  END IF;

  -- Structural ownership and date immutability (aligns with actual production columns)
  IF (OLD.staff_id      IS DISTINCT FROM NEW.staff_id      OR
      OLD.business_date IS DISTINCT FROM NEW.business_date) THEN
    RAISE EXCEPTION 'Structural immutability violation: Closing ownership and business date cannot be modified.'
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
-- 4. PRE-CREATION OVERLOAD DROPS (RESOLVES POSTGREST 42725 AMBIGUITY)
-- ------------------------------------------------------------------------------

-- Drop obsolete record_split_payment overload (from 20261107000000)
DROP FUNCTION IF EXISTS public.record_split_payment(uuid, numeric, numeric, text, text, date, text, text);

-- Drop obsolete submit_daily_closing overloads
DROP FUNCTION IF EXISTS public.submit_daily_closing(uuid, numeric, date);
DROP FUNCTION IF EXISTS public.submit_daily_closing(uuid, numeric, date, numeric);
DROP FUNCTION IF EXISTS public.submit_daily_closing(date, numeric, text, uuid);

-- Drop obsolete record_lab_payment overload
DROP FUNCTION IF EXISTS public.record_lab_payment(uuid, numeric, text, text, date, text);

-- Drop obsolete apply_closing_correction overload
DROP FUNCTION IF EXISTS public.apply_closing_correction(uuid, numeric, text, uuid);

-- Drop obsolete verify_daily_closing overload
DROP FUNCTION IF EXISTS public.verify_daily_closing(uuid, text);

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
  IF p_receiving_staff_id IS NOT NULL AND p_receiving_staff_id <> v_caller_staff_id THEN
    IF NOT COALESCE(v_is_super, false) THEN
      RAISE EXCEPTION 'Unauthorized: Only superusers can record payments for other staff profiles'
        USING ERRCODE = '42501';
    END IF;
    v_target_staff_id := p_receiving_staff_id;
  ELSE
    v_target_staff_id := v_caller_staff_id;
  END IF;

  SELECT full_name INTO v_staff_name
  FROM public.staff_profiles WHERE id = v_target_staff_id;

  -- Step 3: Input Validation
  IF p_visit_id IS NULL THEN
    RAISE EXCEPTION 'Visit ID is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_business_date IS NULL THEN
    RAISE EXCEPTION 'Business date is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_cash_amount IS NULL THEN
    RAISE EXCEPTION 'Cash amount is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_transfer_amount IS NULL THEN
    RAISE EXCEPTION 'Transfer amount is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_cash_amount < 0.00 OR p_transfer_amount < 0.00 THEN
    RAISE EXCEPTION 'Payment split amounts cannot be negative' USING ERRCODE = '22023';
  END IF;

  IF p_cash_amount = 0.00 AND p_transfer_amount = 0.00 THEN
    RAISE EXCEPTION 'Payment must have at least one positive tender amount (cash or transfer)' USING ERRCODE = '22023';
  END IF;

  v_total_amount := round((p_cash_amount + p_transfer_amount)::numeric, 2);
  IF v_total_amount <= 0.00 THEN
    RAISE EXCEPTION 'Total payment amount must be greater than zero' USING ERRCODE = '22023';
  END IF;

  IF p_cash_amount > 0 AND (p_cash_receipt_number IS NULL OR trim(p_cash_receipt_number) = '') THEN
    RAISE EXCEPTION 'Cash receipt number is required when cash amount > 0' USING ERRCODE = '22023';
  END IF;

  IF p_transfer_amount > 0 AND (p_transfer_receipt_number IS NULL OR trim(p_transfer_receipt_number) = '') THEN
    RAISE EXCEPTION 'Transfer receipt number is required when transfer amount > 0' USING ERRCODE = '22023';
  END IF;

  IF p_cash_amount > 0 AND p_transfer_amount > 0 AND p_cash_receipt_number = p_transfer_receipt_number THEN
    RAISE EXCEPTION 'Cash and transfer receipt numbers must be distinct for split legs' USING ERRCODE = '22023';
  END IF;

  -- Step 4: Idempotency Check & Nonce Advisory Lock
  v_effective_nonce := COALESCE(
    NULLIF(trim(p_nonce), ''),
    'SPLIT-PAY-' || md5(
      p_visit_id::text || ':' || 
      round(p_cash_amount::numeric, 2)::text || ':' || 
      round(p_transfer_amount::numeric, 2)::text || ':' || 
      trim(COALESCE(p_cash_receipt_number, '')) || ':' || 
      trim(COALESCE(p_transfer_receipt_number, '')) || ':' || 
      p_business_date::text || ':' || 
      v_target_staff_id::text
    )
  );

  -- Acquire Level 0 Idempotency Advisory Lock to serialize concurrent retries
  PERFORM pg_advisory_xact_lock(hashtext('payment_nonce:' || v_effective_nonce));

  v_request_hash := md5(
    p_visit_id::text || '|' || 
    round(p_cash_amount::numeric, 2)::text || '|' || 
    round(p_transfer_amount::numeric, 2)::text || '|' || 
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

  -- Step 5: Acquire Level 1 Shift Mutex Lock
  PERFORM pg_advisory_xact_lock(
    hashtext('staff_shift_mutex:' || v_target_staff_id::text || ':' || p_business_date::text)
  );

  -- Step 6: Acquire Level 2 Parent Visit Row Lock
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

    -- Add transfer verification queue entry
    INSERT INTO public.transfer_verifications (payment_id, status)
    VALUES (v_transfer_payment_id, 'pending');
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
                       END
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
$$;

-- ------------------------------------------------------------------------------
-- 6. CANONICAL RPC 2: submit_daily_closing() (PRODUCTION COLUMNS ALIGNED)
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

  -- Step 7: Cumulative Cash and Multi-Closing Determination
  SELECT COALESCE(SUM(physical_cash_submitted), 0.00)
  INTO v_prev_cumulative_cash
  FROM public.daily_closings
  WHERE staff_id = v_target_staff_id AND business_date = p_business_date;

  v_cumulative_cash  := round((v_prev_cumulative_cash + p_physical_cash)::numeric, 2);
  v_total_sales      := round((v_expected_cash + v_expected_transfer)::numeric, 2);
  v_total_received   := round((v_cumulative_cash + v_expected_transfer)::numeric, 2);
  v_difference       := round((v_total_received - v_total_sales)::numeric, 2);
  v_cash_discrepancy := round((v_cumulative_cash - v_expected_cash)::numeric, 2);

  -- Step 8: Insert Closing Record into Actual Production Columns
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
    review_notes,
    submitted_at
  ) VALUES (
    v_target_staff_id,
    v_staff_name,
    p_business_date,
    round(p_physical_cash::numeric, 2),
    v_expected_transfer,
    v_expected_cash,
    v_expected_transfer,
    v_total_sales,
    v_total_received,
    v_difference,
    v_cash_discrepancy,
    2,
    'submitted',
    p_notes,
    now()
  ) RETURNING id INTO v_closing_id;

  -- Step 9: Link Open Payments to this Closing
  IF array_length(v_candidate_payment_ids, 1) > 0 THEN
    UPDATE public.payments
    SET snapshot_status = 'closed',
        closing_id      = v_closing_id
    WHERE id = ANY(v_candidate_payment_ids);
  END IF;

  -- Step 10: Audit Log
  INSERT INTO public.audit_logs (
    id, action, entity_type, entity_id, staff_id, staff_name, new_values, created_at
  ) VALUES (
    gen_random_uuid(),
    'SUBMIT_DAILY_CLOSING',
    'daily_closings',
    v_closing_id::text,
    v_caller_staff_id,
    v_staff_name,
    jsonb_build_object(
      'closing_id',                v_closing_id,
      'staff_id',                  v_target_staff_id,
      'business_date',             p_business_date,
      'physical_cash_submitted',   p_physical_cash,
      'cumulative_cash_submitted', v_cumulative_cash,
      'expected_cash',             v_expected_cash,
      'expected_transfer',         v_expected_transfer,
      'transfer_amount_submitted', v_expected_transfer,
      'caller_actual_transfer',    p_actual_transfer,
      'total_sales',               v_total_sales,
      'total_received',            v_total_received,
      'difference',                v_difference,
      'cash_discrepancy',          v_cash_discrepancy,
      'payments_closed_count',     COALESCE(array_length(v_candidate_payment_ids, 1), 0),
      'reconciliation_version',    2
    ),
    now()
  );

  RETURN v_closing_id;
END;
$$;

-- ------------------------------------------------------------------------------
-- 7. CANONICAL RPC 3: record_lab_payment() (RETRY-SAFE NONCE DESIGN)
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.record_lab_payment(
  p_visit_id        UUID,
  p_amount          NUMERIC,
  p_payment_method  TEXT,
  p_receipt_number  TEXT,
  p_business_date   DATE DEFAULT current_date,
  p_notes           TEXT DEFAULT NULL,
  p_nonce           TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_res             JSONB;
  v_effective_nonce TEXT;
BEGIN
  -- Step 1: Input Validation
  IF p_visit_id IS NULL THEN
    RAISE EXCEPTION 'Visit ID is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_amount IS NULL OR p_amount <= 0.00 THEN
    RAISE EXCEPTION 'Payment amount must be greater than zero and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_payment_method IS NULL OR trim(p_payment_method) = '' THEN
    RAISE EXCEPTION 'Payment method is mandatory and cannot be null or empty' USING ERRCODE = '22023';
  END IF;

  IF p_receipt_number IS NULL OR trim(p_receipt_number) = '' THEN
    RAISE EXCEPTION 'Receipt number is mandatory and cannot be null or empty' USING ERRCODE = '22023';
  END IF;

  IF p_business_date IS NULL THEN
    RAISE EXCEPTION 'Business date is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  -- Step 2: Idempotency Nonce Resolution
  -- Re-use caller nonce if provided; fallback to deterministic hash distinguishing
  -- payment method, business date, visit ID, receipt number, and amount.
  v_effective_nonce := COALESCE(
    NULLIF(trim(p_nonce), ''),
    'LEGACY-PAY-' || md5(
      p_visit_id::text || ':' || 
      lower(trim(p_payment_method)) || ':' || 
      trim(p_receipt_number) || ':' || 
      round(p_amount::numeric, 2)::text || ':' || 
      p_business_date::text
    )
  );

  IF lower(trim(p_payment_method)) = 'cash' THEN
    v_res := public.record_split_payment(
      p_visit_id                => p_visit_id,
      p_cash_amount             => p_amount,
      p_transfer_amount         => 0.00,
      p_cash_receipt_number     => p_receipt_number,
      p_transfer_receipt_number => NULL,
      p_business_date           => p_business_date,
      p_notes                   => p_notes,
      p_nonce                   => v_effective_nonce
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
      p_nonce                   => v_effective_nonce
    );
    RETURN (v_res->>'transfer_payment_id')::UUID;
  ELSE
    RAISE EXCEPTION 'Invalid payment method: %, must be Cash or Transfer.', p_payment_method USING ERRCODE = '22023';
  END IF;
END;
$$;

-- ------------------------------------------------------------------------------
-- 8. CANONICAL RPC 4: cancel_lab_payment() (AUDIT HARDENED)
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
  v_caller_id           UUID;
  v_caller_name         TEXT;
  v_is_super            BOOLEAN;
  v_meta_visit_id       UUID;
  v_meta_staff_id       UUID;
  v_meta_business_date  DATE;
  v_payment_row         public.payments%ROWTYPE;
  v_visit_row           public.patient_visits%ROWTYPE;
  v_new_paid            NUMERIC(14, 2);
  v_new_balance         NUMERIC(14, 2);
BEGIN
  -- Step 1: Caller Authentication & Authorization
  v_caller_id := public.current_staff_id();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required: active staff profile not found' USING ERRCODE = '42501';
  END IF;

  SELECT public.is_superuser() INTO v_is_super;
  IF NOT COALESCE(v_is_super, false) THEN
    RAISE EXCEPTION 'Unauthorized: Only superusers can cancel payments' USING ERRCODE = '42501';
  END IF;

  SELECT full_name INTO v_caller_name
  FROM public.staff_profiles WHERE id = v_caller_id;

  -- Step 2: Input Validation
  IF p_payment_id IS NULL THEN
    RAISE EXCEPTION 'Payment ID is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_reason IS NULL OR trim(p_reason) = '' THEN
    RAISE EXCEPTION 'Cancellation reason is required' USING ERRCODE = '22023';
  END IF;

  -- Step 3: Initial Metadata Probe (Unlocked)
  SELECT visit_id, receiving_staff_id, business_date
  INTO v_meta_visit_id, v_meta_staff_id, v_meta_business_date
  FROM public.payments
  WHERE id = p_payment_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Payment % not found', p_payment_id USING ERRCODE = 'P0002';
  END IF;

  -- Step 4: Level 1 Shift Mutex Acquisition
  PERFORM pg_advisory_xact_lock(
    hashtext('staff_shift_mutex:' || v_meta_staff_id::text || ':' || v_meta_business_date::text)
  );

  -- Step 5: Level 2 Parent Visit Row Lock
  SELECT * INTO v_visit_row
  FROM public.patient_visits
  WHERE id = v_meta_visit_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Parent visit % not found', v_meta_visit_id USING ERRCODE = 'P0002';
  END IF;

  -- Step 6: Level 4 Payment Row Lock
  SELECT * INTO v_payment_row
  FROM public.payments
  WHERE id = p_payment_id
  FOR UPDATE;

  -- Step 7: Lock-Target Validation Guard
  IF (v_payment_row.visit_id           IS DISTINCT FROM v_meta_visit_id OR
      v_payment_row.receiving_staff_id IS DISTINCT FROM v_meta_staff_id OR
      v_payment_row.business_date      IS DISTINCT FROM v_meta_business_date) THEN
    RAISE EXCEPTION 'Concurrency conflict: Target payment lock attributes changed during serialization'
      USING ERRCODE = '40001';
  END IF;

  -- Step 8: State Invariant Checks
  IF v_payment_row.is_cancelled THEN
    RAISE EXCEPTION 'Payment % is already cancelled', p_payment_id USING ERRCODE = '22023';
  END IF;

  IF v_payment_row.snapshot_status IN ('closed', 'legacy_closed') THEN
    RAISE EXCEPTION 'Payment % has already been included in daily closing % and cannot be cancelled',
      p_payment_id, v_payment_row.closing_id USING ERRCODE = '22023';
  END IF;

  -- Step 9: Update Payment Record
  UPDATE public.payments
  SET is_cancelled     = true,
      cancelled_at     = timezone('utc', now()),
      cancelled_by     = v_caller_id,
      cancelled_reason = trim(p_reason)
  WHERE id = p_payment_id;

  -- Step 10: Recalculate and Update Visit Balances
  v_new_paid    := round((v_visit_row.paid_amount - v_payment_row.amount)::numeric, 2);
  v_new_balance := round((v_visit_row.total_amount - v_new_paid)::numeric, 2);

  UPDATE public.patient_visits
  SET paid_amount    = v_new_paid,
      balance_amount = v_new_balance,
      status         = CASE 
                         WHEN v_new_balance > 0.00 AND status = 'completed' THEN 'pending'
                         ELSE status 
                       END
  WHERE id = v_meta_visit_id;

  -- Step 11: Audit Log
  INSERT INTO public.audit_logs (
    id, action, entity_type, entity_id, staff_id, staff_name, old_values, new_values, created_at
  ) VALUES (
    gen_random_uuid(),
    'CANCEL_PAYMENT',
    'payments',
    p_payment_id::text,
    v_caller_id,
    v_caller_name,
    jsonb_build_object('amount', v_payment_row.amount, 'is_cancelled', false),
    jsonb_build_object('amount', v_payment_row.amount, 'is_cancelled', true, 'reason', p_reason),
    now()
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 9. CANONICAL RPC 5: apply_closing_correction() (PRODUCTION ALIGNED)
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
  v_authorizer_id       UUID;
  v_authorizer_name     TEXT;
  v_is_super            BOOLEAN;
  v_meta_staff_id       UUID;
  v_meta_business_date  DATE;
  v_target_closing      public.daily_closings%ROWTYPE;
  v_cash_diff           NUMERIC(14, 2);
  v_cascaded_ids        UUID[] := ARRAY[]::UUID[];
BEGIN
  -- Step 1: Caller Authentication & Superuser Authorization
  v_authorizer_id := public.current_staff_id();
  IF v_authorizer_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required: active staff profile not found' USING ERRCODE = '42501';
  END IF;

  SELECT public.is_superuser() INTO v_is_super;
  IF NOT COALESCE(v_is_super, false) THEN
    RAISE EXCEPTION 'Unauthorized: Closing corrections require superuser authorization' USING ERRCODE = '42501';
  END IF;

  IF p_authorized_by <> v_authorizer_id THEN
    RAISE EXCEPTION 'Spoofing guard: authorized_by must match authenticated caller' USING ERRCODE = '22023';
  END IF;

  SELECT full_name INTO v_authorizer_name
  FROM public.staff_profiles WHERE id = v_authorizer_id;

  -- Step 2: Input Validation
  IF p_closing_id IS NULL THEN
    RAISE EXCEPTION 'Closing ID is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  IF p_new_cash IS NULL OR p_new_cash < 0 THEN
    RAISE EXCEPTION 'New cash amount must be non-negative' USING ERRCODE = '22023';
  END IF;

  IF p_reason IS NULL OR trim(p_reason) = '' THEN
    RAISE EXCEPTION 'Correction reason is required' USING ERRCODE = '22023';
  END IF;

  -- Step 3: Initial Metadata Probe (Unlocked)
  SELECT staff_id, business_date
  INTO v_meta_staff_id, v_meta_business_date
  FROM public.daily_closings
  WHERE id = p_closing_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Daily closing % not found', p_closing_id USING ERRCODE = 'P0002';
  END IF;

  -- Step 4: Level 1 Shift Mutex Acquisition
  PERFORM pg_advisory_xact_lock(
    hashtext('staff_shift_mutex:' || v_meta_staff_id::text || ':' || v_meta_business_date::text)
  );

  -- Step 5: Level 5 Target Closing Row Lock
  SELECT * INTO v_target_closing
  FROM public.daily_closings
  WHERE id = p_closing_id
  FOR UPDATE;

  -- Step 6: Lock-Target Validation Guard
  IF (v_target_closing.staff_id      IS DISTINCT FROM v_meta_staff_id OR
      v_target_closing.business_date IS DISTINCT FROM v_meta_business_date) THEN
    RAISE EXCEPTION 'Concurrency conflict: Target closing attributes changed during lock acquisition'
      USING ERRCODE = '40001';
  END IF;

  -- Step 6.1: Identify and Lock All Subsequent Closings for Same Staff & Business Date
  SELECT COALESCE(array_agg(id ORDER BY submitted_at ASC, id ASC), ARRAY[]::UUID[])
  INTO v_cascaded_ids
  FROM (
    SELECT id, submitted_at
    FROM public.daily_closings
    WHERE staff_id = v_meta_staff_id
      AND business_date = v_meta_business_date
      AND (submitted_at, id) > (v_target_closing.submitted_at, v_target_closing.id)
    ORDER BY submitted_at ASC, id ASC
    FOR UPDATE
  ) sub;

  -- Step 7: Calculate Difference on This Specific Submission Row
  v_cash_diff := round((p_new_cash - v_target_closing.physical_cash_submitted)::numeric, 2);

  -- Step 8: Transaction Authorization Token Registration
  -- Authorize target closing
  INSERT INTO internal.closing_correction_authorizations (closing_id, authorized_by, xact_id)
  VALUES (p_closing_id, v_authorizer_id, pg_current_xact_id()::text)
  ON CONFLICT (closing_id, xact_id) DO NOTHING;

  -- Authorize all cascaded subsequent closings (even if already approved)
  IF array_length(v_cascaded_ids, 1) > 0 THEN
    INSERT INTO internal.closing_correction_authorizations (closing_id, authorized_by, xact_id)
    SELECT unnest_id, v_authorizer_id, pg_current_xact_id()::text
    FROM unnest(v_cascaded_ids) AS unnest_id
    ON CONFLICT (closing_id, xact_id) DO NOTHING;
  END IF;

  -- Step 9: Update Target Closing Row (Using Actual Production Columns)
  UPDATE public.daily_closings
  SET physical_cash_submitted = p_new_cash,
      total_received          = round((COALESCE(total_received, 0.00) + v_cash_diff)::numeric, 2),
      difference              = round((COALESCE(difference, 0.00) + v_cash_diff)::numeric, 2),
      cash_discrepancy        = round((COALESCE(cash_discrepancy, 0.00) + v_cash_diff)::numeric, 2),
      status                  = 'corrected',
      reviewed_by             = v_authorizer_id,
      reviewer_name           = v_authorizer_name,
      reviewed_at             = timezone('utc', now()),
      review_notes            = COALESCE(review_notes || E'\n', '') || '[Correction Reason]: ' || trim(p_reason)
  WHERE id = p_closing_id;

  -- Step 10: Cascade Adjustment to Subsequent Closings for Same Staff & Business Date
  IF array_length(v_cascaded_ids, 1) > 0 THEN
    UPDATE public.daily_closings
    SET total_received   = round((COALESCE(total_received, 0.00) + v_cash_diff)::numeric, 2),
        difference       = round((COALESCE(difference, 0.00) + v_cash_diff)::numeric, 2),
        cash_discrepancy = round((COALESCE(cash_discrepancy, 0.00) + v_cash_diff)::numeric, 2),
        review_notes     = COALESCE(review_notes || E'\n', '') || 
                           '[Cascaded Correction from ' || p_closing_id::text || ']: cash_diff = ' || v_cash_diff::text
    WHERE id = ANY(v_cascaded_ids);
  END IF;

  -- Step 11: Insert Immutable Audit Record into closing_corrections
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
    v_authorizer_name,
    now(),
    v_cascaded_ids
  );

  -- Step 12: Audit Log Entry
  INSERT INTO public.audit_logs (
    id, action, entity_type, entity_id, staff_id, staff_name, old_values, new_values, created_at
  ) VALUES (
    gen_random_uuid(),
    'CLOSING_CORRECTION',
    'daily_closings',
    p_closing_id::text,
    v_authorizer_id,
    v_authorizer_name,
    jsonb_build_object(
      'physical_cash_submitted', v_target_closing.physical_cash_submitted,
      'cash_discrepancy',        v_target_closing.cash_discrepancy
    ),
    jsonb_build_object(
      'physical_cash_submitted', p_new_cash,
      'cash_diff',               v_cash_diff,
      'reason',                  p_reason,
      'cascaded_to',             v_cascaded_ids
    ),
    now()
  );

  -- Step 13: Clean up transaction authorization tokens before commit
  DELETE FROM internal.closing_correction_authorizations
  WHERE xact_id = pg_current_xact_id()::text;
END;
$$;

-- ------------------------------------------------------------------------------
-- 10. CANONICAL RPC 6: verify_daily_closing() (PRODUCTION STATUS CHECK ALIGNED)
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
  v_verifier_id         UUID;
  v_verifier_name       TEXT;
  v_is_super            BOOLEAN;
  v_meta_staff_id       UUID;
  v_meta_business_date  DATE;
  v_target_closing      public.daily_closings%ROWTYPE;
BEGIN
  -- Step 1: Caller Authentication & Authorization
  v_verifier_id := public.current_staff_id();
  IF v_verifier_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required: active staff profile not found' USING ERRCODE = '42501';
  END IF;

  SELECT public.is_superuser() INTO v_is_super;
  IF NOT COALESCE(v_is_super, false) THEN
    RAISE EXCEPTION 'Unauthorized: Only superusers can verify daily closings' USING ERRCODE = '42501';
  END IF;

  SELECT full_name INTO v_verifier_name
  FROM public.staff_profiles WHERE id = v_verifier_id;

  -- Step 2: Input Validation
  IF p_closing_id IS NULL THEN
    RAISE EXCEPTION 'Closing ID is mandatory and cannot be null' USING ERRCODE = '22023';
  END IF;

  -- Step 3: Initial Metadata Probe (Unlocked)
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
  SELECT * INTO v_target_closing
  FROM public.daily_closings
  WHERE id = p_closing_id
  FOR UPDATE;

  -- Revalidate target metadata
  IF (v_target_closing.staff_id      IS DISTINCT FROM v_meta_staff_id OR
      v_target_closing.business_date IS DISTINCT FROM v_meta_business_date) THEN
    RAISE EXCEPTION 'Concurrency conflict: Target closing attributes changed during lock acquisition'
      USING ERRCODE = '40001';
  END IF;

  -- Idempotency check: already approved
  IF v_target_closing.status = 'approved' THEN
    RETURN;
  END IF;

  -- Permitted transition check (production constraint daily_closings_status_check permits 'submitted', 'approved', 'investigating', 'corrected')
  IF v_target_closing.status NOT IN ('submitted', 'corrected') THEN
    RAISE EXCEPTION 'Cannot approve daily closing % in status "%"', p_closing_id, v_target_closing.status
      USING ERRCODE = '22023';
  END IF;

  -- Step 6: Update Closing Status to 'approved' (Actual Production Column Alignment)
  UPDATE public.daily_closings
  SET status        = 'approved',
      reviewed_by   = v_verifier_id,
      reviewer_name = v_verifier_name,
      reviewed_at   = timezone('utc', now()),
      review_notes  = CASE 
                        WHEN p_notes IS NOT NULL AND trim(p_notes) <> '' 
                        THEN COALESCE(review_notes || E'\n', '') || '[Verification Note]: ' || trim(p_notes)
                        ELSE review_notes 
                      END
  WHERE id = p_closing_id;

  -- Step 7: Audit Log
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
      'review_notes', p_notes
    ),
    now()
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 11. SECURITY PRIVILEGES, EXECUTE GRANTS & RLS POLICIES
-- ------------------------------------------------------------------------------

-- 11.1 Revoke Public and Anonymous Execution on All 6 RPCs
REVOKE ALL ON FUNCTION public.record_split_payment(UUID, NUMERIC, NUMERIC, TEXT, TEXT, DATE, TEXT, TEXT, UUID, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.submit_daily_closing(UUID, NUMERIC, DATE, NUMERIC, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.record_lab_payment(UUID, NUMERIC, TEXT, TEXT, DATE, TEXT, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.cancel_lab_payment(UUID, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.apply_closing_correction(UUID, NUMERIC, TEXT, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.verify_daily_closing(UUID, TEXT) FROM PUBLIC, anon;

-- 11.2 Grant Execution Exclusively to Authenticated Staff and Service Role
GRANT EXECUTE ON FUNCTION public.record_split_payment(UUID, NUMERIC, NUMERIC, TEXT, TEXT, DATE, TEXT, TEXT, UUID, UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.submit_daily_closing(UUID, NUMERIC, DATE, NUMERIC, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_lab_payment(UUID, NUMERIC, TEXT, TEXT, DATE, TEXT, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_lab_payment(UUID, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.apply_closing_correction(UUID, NUMERIC, TEXT, UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.verify_daily_closing(UUID, TEXT) TO authenticated, service_role;

-- 11.3 RLS Policies for payments table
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

-- 11.4 RLS Policies for daily_closings table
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

-- 11.5 RLS Policies for closing_corrections table (Aligned with Production Columns)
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

