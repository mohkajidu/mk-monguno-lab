-- =============================================================================
-- Migration: 20261114000000_patient_schema_and_allocator.sql
-- Description:
--   1. Enhances public.patients schema:
--      - raw_age_input (TEXT NULL): Preserves original clinical/transcribed age.
--      - manual_review_required (BOOLEAN NOT NULL DEFAULT false): Flags pediatric / ambiguous records.
--      - original_excel_number (TEXT NULL): Audit traceability to physical register.
--   2. Enables pg_trgm and builds GIN trigram indexes for live substring searches
--      plus a B-tree index on age_years.
--   3. Updates allocate_next_patient_number() to support unpadded raw integers (e.g. 963, 964).
--   4. Updates register_patient() RPC to accept numerical age and raw age notes.
--
-- ARCHITECTURAL TIMING & MIGRATION ORDERING NOTE:
--   This migration is explicitly timestamped 20261114000000 because the repository
--   already contains committed baseline migrations spanning through:
--     - 20261109000000_client_requirements_hardening.sql (which defined register_patient with 9 args)
--     - 20261110000000_allow_multiple_daily_closings.sql
--     - 20261111000000_staff_catalogue_perms_and_result_approval.sql
--     - 20261112000000_correct_staff_catalogue_perms_and_lifecycle.sql
--     - 20261113000000_enforce_test_results_draft_ownership.sql
--   Supabase migration runners execute scripts strictly in ascending lexicographical/
--   timestamp order. Timestamping this migration with the current calendar date
--   (e.g., 20261107...) would place it BEFORE 20261109000000, causing 20261109000000
--   to overwrite the register_patient() RPC and break schema compatibility, or causing
--   the migration runner to reject out-of-order execution against applied migrations.
--   Therefore, 20261114000000 is the intentional, verified, and mandatory sequence
--   prefix to ensure clean execution after 20261113000000.
-- =============================================================================

-- Step 1: Add new columns to public.patients
ALTER TABLE public.patients
  ADD COLUMN IF NOT EXISTS raw_age_input TEXT NULL,
  ADD COLUMN IF NOT EXISTS manual_review_required BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS original_excel_number TEXT NULL,
  ADD COLUMN IF NOT EXISTS historical_tests_requested TEXT NULL;

-- Step 2: Enable pg_trgm extension and create search indexes
CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE INDEX IF NOT EXISTS idx_patients_full_name_trgm
  ON public.patients USING gin (full_name gin_trgm_ops);

CREATE INDEX IF NOT EXISTS idx_patients_patient_number_trgm
  ON public.patients USING gin (patient_number gin_trgm_ops);

CREATE INDEX IF NOT EXISTS idx_patients_age_years
  ON public.patients (age_years)
  WHERE age_years IS NOT NULL;

-- Step 3: Update allocate_next_patient_number() to support unpadded raw integer format
CREATE OR REPLACE FUNCTION public.allocate_next_patient_number()
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
    v_seq    integer;
    v_prefix text;
    v_format text;
    v_year   integer;
    v_result text;
begin
    -- 1. Security Check: Active Staff or Service Role Required
    if current_staff_id() is null and coalesce(auth.role(), '') <> 'service_role' then
        raise exception 'Authentication required: active staff profile or service role required.'
            using errcode = '42501';
    end if;

    -- 2. Concurrency Control: Exclusive row lock on lab_settings
    select next_patient_seq, patient_number_prefix, patient_number_format
    into   v_seq, v_prefix, v_format
    from   public.lab_settings
    where  id = 'default'
    for update;

    if not found then
        raise exception 'Configuration error: default lab_settings row not found.'
            using errcode = 'P0002';
    end if;

    v_year := extract(year from current_date)::integer;

    -- 3. Format Resolution:
    --    - '{SEQ}' or '{RAW_SEQ}': Unpadded raw integer (e.g. '963')
    --    - '{PAD_SEQ}': 4-digit zero-padded sequence (e.g. '0963')
    --    - '{PREFIX}-{YYYY}-{PAD_SEQ}': Structured lab code
    if coalesce(v_format, '{SEQ}') in ('{SEQ}', '{RAW_SEQ}') then
        v_result := v_seq::text;
    elsif v_format = '{PAD_SEQ}' then
        v_result := lpad(v_seq::text, 4, '0');
    else
        v_result := replace(
                        replace(
                            replace(
                                replace(v_format, '{PREFIX}', coalesce(v_prefix, 'LAB')),
                                '{YYYY}', v_year::text
                            ),
                            '{PAD_SEQ}', lpad(v_seq::text, 4, '0')
                        ),
                        '{SEQ}', v_seq::text
                    );
    end if;

    -- 4. Increment sequence
    update public.lab_settings
    set    next_patient_seq = v_seq + 1,
           updated_at       = timezone('utc', now())
    where  id = 'default';

    return v_result;
end;
$function$;

-- Step 3b: Configure default lab_settings to bare integer format starting at 963
-- Safeguard: If next_patient_seq has already advanced past 963 or walk-in patients exist,
-- never rewind the sequence; preserve the highest allocated sequence to prevent duplicates.
-- Regardless of previous format (e.g. {SEQ}, LAB-{YYYY}-{PAD_SEQ}), existing next_patient_seq
-- is always included in the GREATEST() calculation so sequences are never reset downwards.
UPDATE public.lab_settings
SET patient_number_format = '{SEQ}',
    patient_number_prefix = '',
    next_patient_seq      = GREATEST(
      coalesce(next_patient_seq, 963),
      963,
      coalesce((SELECT MAX(patient_number::bigint) + 1 FROM public.patients WHERE patient_number ~ '^\d+$'), 963)
    ),
    updated_at            = timezone('utc', now())
WHERE id = 'default';

-- Step 3c: Payment Immutability State Machine Hardening
-- Adds a transaction-authorized detachment mechanism to fn_protect_payment_immutability().
-- Allows PostgreSQL foreign-key ON DELETE SET NULL cascades to detach payments from legacy
-- training patients and visits during patient replacement operations, without disabling
-- or dropping trg_payments_protect_immutability, without session_replication_role bypass,
-- and preserving absolute immutability of amount, receipt_number, payment_method, closing_id, etc.
CREATE SCHEMA IF NOT EXISTS internal;
REVOKE ALL ON SCHEMA internal FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA internal TO service_role, postgres;

CREATE TABLE IF NOT EXISTS internal.payment_detachment_authorizations (
  xact_id             TEXT NOT NULL,
  payment_id          UUID NOT NULL REFERENCES public.payments(id) ON DELETE CASCADE,
  expected_patient_id UUID,
  expected_visit_id   UUID,
  permitted_operation TEXT NOT NULL CHECK (permitted_operation IN ('DETACH', 'RESTORE')),
  authorized_by       UUID REFERENCES public.staff_profiles(id) ON DELETE SET NULL,
  authorized_at       TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),
  PRIMARY KEY (xact_id, payment_id)
);
REVOKE ALL ON TABLE internal.payment_detachment_authorizations FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE internal.payment_detachment_authorizations TO service_role, postgres;

CREATE OR REPLACE FUNCTION public.fn_protect_payment_immutability()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_auth_patient_id UUID;
  v_auth_visit_id   UUID;
  v_auth_op         TEXT;
  v_patient_valid   BOOLEAN := false;
  v_visit_valid     BOOLEAN := false;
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
    -- Look up exact-value transaction authorization record
    IF EXISTS (
      SELECT 1 FROM information_schema.tables 
      WHERE table_schema = 'internal' AND table_name = 'payment_detachment_authorizations'
    ) THEN
      SELECT expected_patient_id, expected_visit_id, permitted_operation
      INTO v_auth_patient_id, v_auth_visit_id, v_auth_op
      FROM internal.payment_detachment_authorizations
      WHERE xact_id = pg_current_xact_id()::text 
        AND payment_id = OLD.id;
    END IF;

    -- Privilege and configuration validation:
    -- Whenever an authorization record exists (v_auth_op IS NOT NULL), strictly require BOTH:
    -- 1. Transaction-scoped configuration setting app.allow_payment_patient_detachment IS NOT DISTINCT FROM 'on'
    -- 2. Privileged caller role (service_role, postgres, supabase_admin, or superuser staff)
    -- If either requirement fails, authorization is unconditionally invalidated (v_auth_op := NULL).
    IF v_auth_op IS NOT NULL THEN
      IF current_setting('app.allow_payment_patient_detachment', true) IS DISTINCT FROM 'on'
         OR NOT (
           coalesce(auth.role(), '') = 'service_role' 
           OR SESSION_USER IN ('postgres', 'supabase_admin')
           OR (SELECT role FROM public.staff_profiles WHERE id = public.current_staff_id()) = 'superuser'
         ) THEN
        v_auth_op := NULL; -- Invalidate authorization if either condition fails
      END IF;
    END IF;

    -- Evaluate patient_id transition strictly
    IF OLD.patient_id IS NOT DISTINCT FROM NEW.patient_id THEN
      v_patient_valid := true; -- Unchanged
    ELSIF v_auth_op = 'DETACH' THEN
      -- Permit ONLY: exact original patient ID -> NULL
      IF OLD.patient_id IS NOT DISTINCT FROM v_auth_patient_id AND NEW.patient_id IS NULL THEN
        v_patient_valid := true;
      END IF;
    ELSIF v_auth_op = 'RESTORE' THEN
      -- Permit ONLY: NULL -> exact original patient ID
      IF OLD.patient_id IS NULL AND NEW.patient_id IS NOT DISTINCT FROM v_auth_patient_id THEN
        v_patient_valid := true;
      END IF;
    END IF;

    -- Evaluate visit_id transition strictly
    IF OLD.visit_id IS NOT DISTINCT FROM NEW.visit_id THEN
      v_visit_valid := true; -- Unchanged
    ELSIF v_auth_op = 'DETACH' THEN
      -- Permit ONLY: exact original visit ID -> NULL
      IF OLD.visit_id IS NOT DISTINCT FROM v_auth_visit_id AND NEW.visit_id IS NULL THEN
        v_visit_valid := true;
      END IF;
    ELSIF v_auth_op = 'RESTORE' THEN
      -- Permit ONLY: NULL -> exact original visit ID
      IF OLD.visit_id IS NULL AND NEW.visit_id IS NOT DISTINCT FROM v_auth_visit_id THEN
        v_visit_valid := true;
      END IF;
    END IF;

    -- Invariant A: Cancelled payments are permanently immutable
    IF OLD.is_cancelled = true THEN
      -- If exact-value transition is valid, verify all other 11 fields remain strictly immutable
      IF v_patient_valid AND v_visit_valid THEN
        IF (OLD.amount              IS DISTINCT FROM NEW.amount              OR
            OLD.payment_method      IS DISTINCT FROM NEW.payment_method      OR
            OLD.receiving_staff_id  IS DISTINCT FROM NEW.receiving_staff_id  OR
            OLD.business_date       IS DISTINCT FROM NEW.business_date       OR
            OLD.receipt_number      IS DISTINCT FROM NEW.receipt_number      OR
            OLD.snapshot_status     IS DISTINCT FROM NEW.snapshot_status     OR
            OLD.closing_id          IS DISTINCT FROM NEW.closing_id          OR
            OLD.is_cancelled        IS DISTINCT FROM NEW.is_cancelled        OR
            OLD.cancelled_at        IS DISTINCT FROM NEW.cancelled_at        OR
            OLD.cancelled_by        IS DISTINCT FROM NEW.cancelled_by        OR
            OLD.cancelled_reason    IS DISTINCT FROM NEW.cancelled_reason) THEN
          RAISE EXCEPTION 'Immutability violation: Cancelled payment % core attributes cannot be modified.', OLD.id
            USING ERRCODE = '22023';
        END IF;
        RETURN NEW;
      END IF;

      -- Standard strict invariant for cancelled payments:
      RAISE EXCEPTION 'Immutability violation: Cancelled payment % cannot be modified.', OLD.id
        USING ERRCODE = '22023';
    END IF;

    -- Invariant B: Closed payments cannot be reopened
    IF OLD.snapshot_status IN ('closed', 'legacy_closed') AND NEW.snapshot_status = 'open' THEN
      RAISE EXCEPTION 'State machine violation: Closed payment % cannot be reopened to open status.', OLD.id
        USING ERRCODE = '22023';
    END IF;

    -- Invariant C: Financial and structural immutability once created
    IF (OLD.amount             IS DISTINCT FROM NEW.amount             OR
        OLD.payment_method     IS DISTINCT FROM NEW.payment_method     OR
        OLD.receiving_staff_id IS DISTINCT FROM NEW.receiving_staff_id OR
        OLD.business_date      IS DISTINCT FROM NEW.business_date      OR
        OLD.receipt_number     IS DISTINCT FROM NEW.receipt_number) THEN
      RAISE EXCEPTION 'Immutability violation: Core financial attributes of payment % cannot be modified.', OLD.id
        USING ERRCODE = '22023';
    END IF;

    -- Patient and Visit Link Immutability:
    -- Protected against unauthorized modification.
    -- Permits ONLY exact-value authorized transitions (Original -> NULL or NULL -> Original).
    IF NOT v_patient_valid THEN
      RAISE EXCEPTION 'Immutability violation: Payment % patient_id transition is unauthorized or does not match authorized value.', OLD.id
        USING ERRCODE = '22023';
    END IF;

    IF NOT v_visit_valid THEN
      RAISE EXCEPTION 'Immutability violation: Payment % visit_id transition is unauthorized or does not match authorized value.', OLD.id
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

-- Step 4: Drop all legacy overloaded register_patient signatures to prevent PostgREST routing ambiguity
DROP FUNCTION IF EXISTS public.register_patient(text, text, date, integer, text, text, text, text);
DROP FUNCTION IF EXISTS public.register_patient(text, text, date, integer, text, text, text, text, text);
DROP FUNCTION IF EXISTS public.register_patient(text, text, date, integer, text, text, text, text, text, boolean, text);
DROP FUNCTION IF EXISTS public.register_patient(text, text, date, integer, text, text, text, text, text, boolean, text, text);
DROP FUNCTION IF EXISTS public.register_patient(text, text, integer, text, text, text, text, text, boolean, text);

-- Step 5: Re-create unified register_patient() RPC supporting numerical age input only
-- (Removes p_date_of_birth, p_age_category, and automatic Adult/Child category assignment)
CREATE OR REPLACE FUNCTION public.register_patient(
    p_full_name text,
    p_gender text DEFAULT 'Unknown',
    p_age_years integer DEFAULT NULL,
    p_phone text DEFAULT NULL,
    p_email text DEFAULT NULL,
    p_address text DEFAULT NULL,
    p_emergency_contact text DEFAULT NULL,
    p_raw_age_input text DEFAULT NULL,
    p_manual_review_required boolean DEFAULT false,
    p_historical_tests_requested text DEFAULT NULL
)
RETURNS public.patients
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_staff_id       uuid;
    v_staff_name     text;
    v_patient_number text;
    v_new_patient    public.patients%ROWTYPE;
    v_norm_phone     text;
    v_norm_name      text;
    v_existing_id    uuid;
BEGIN
    -- 1. Authentication & Active Staff check
    v_staff_id := public.current_staff_id();
    IF v_staff_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required: caller must have an active staff profile.'
            USING ERRCODE = '42501';
    END IF;

    SELECT full_name INTO v_staff_name
    FROM public.staff_profiles
    WHERE id = v_staff_id;

    -- 2. Validate required fields
    IF p_full_name IS NULL OR trim(p_full_name) = '' THEN
        RAISE EXCEPTION 'Patient full name is required and cannot be blank.'
            USING ERRCODE = '22023';
    END IF;

    IF p_gender IS NOT NULL AND p_gender NOT IN ('Male', 'Female', 'Other', 'Unknown') THEN
        RAISE EXCEPTION 'Invalid gender. Allowed values: Male, Female, Other, Unknown.'
            USING ERRCODE = '22023';
    END IF;

    IF p_age_years IS NOT NULL AND (p_age_years < 0 OR p_age_years > 150) THEN
        RAISE EXCEPTION 'Age in years must be between 0 and 150.'
            USING ERRCODE = '22023';
    END IF;

    -- 3. Duplicate checks
    v_norm_name := lower(trim(p_full_name));
    v_norm_phone := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');

    -- Exact duplicate rule: identical non-empty phone (>= 7 digits) and identical name
    IF length(v_norm_phone) >= 7 THEN
        SELECT id INTO v_existing_id
        FROM public.patients
        WHERE regexp_replace(coalesce(phone, ''), '\D', '', 'g') = v_norm_phone
          AND lower(trim(full_name)) = v_norm_name
        LIMIT 1;

        IF v_existing_id IS NOT NULL THEN
            RAISE EXCEPTION 'A patient with identical name and phone number already exists (ID: %).', v_existing_id
                USING ERRCODE = '23505';
        END IF;
    END IF;

    -- 4. Atomically allocate next patient number
    v_patient_number := public.allocate_next_patient_number();

    -- 5. Insert patient record (numerical age only; no automatic Adult/Child category assignment)
    INSERT INTO public.patients (
        patient_number,
        full_name,
        date_of_birth,
        age_years,
        raw_age_input,
        manual_review_required,
        age_category,
        gender,
        phone,
        email,
        address,
        emergency_contact,
        historical_tests_requested,
        created_by,
        created_at,
        updated_at
    ) VALUES (
        v_patient_number,
        trim(p_full_name),
        NULL, -- Date of birth removed from registration RPC; preserved as NULL for new registrations
        p_age_years,
        nullif(trim(p_raw_age_input), ''),
        coalesce(p_manual_review_required, false),
        NULL, -- Automatic Adult/Child assignment removed; preserved as NULL for new registrations
        coalesce(p_gender, 'Unknown'),
        nullif(trim(p_phone), ''),
        nullif(trim(p_email), ''),
        nullif(trim(p_address), ''),
        nullif(trim(p_emergency_contact), ''),
        nullif(trim(p_historical_tests_requested), ''),
        v_staff_id,
        timezone('utc', now()),
        timezone('utc', now())
    )
    RETURNING * INTO v_new_patient;

    -- 6. Audit logging
    INSERT INTO public.audit_logs (
        action,
        entity_type,
        entity_id,
        staff_id,
        staff_name,
        new_values,
        created_at
    ) VALUES (
        'REGISTER_PATIENT',
        'patients',
        v_new_patient.id::text,
        v_staff_id,
        v_staff_name,
        jsonb_build_object(
            'patient_number', v_new_patient.patient_number,
            'full_name', v_new_patient.full_name,
            'age_years', v_new_patient.age_years,
            'raw_age_input', v_new_patient.raw_age_input,
            'gender', v_new_patient.gender,
            'phone', v_new_patient.phone
        ),
        timezone('utc', now())
    );

    RETURN v_new_patient;
END;
$$;

-- Step 6: Secure Execution Permissions on register_patient RPC
REVOKE ALL ON FUNCTION public.register_patient(
    text, text, integer, text, text, text, text, text, boolean, text
) FROM PUBLIC;

REVOKE ALL ON FUNCTION public.register_patient(
    text, text, integer, text, text, text, text, text, boolean, text
) FROM anon;

GRANT EXECUTE ON FUNCTION public.register_patient(
    text, text, integer, text, text, text, text, text, boolean, text
) TO authenticated, service_role;

COMMENT ON FUNCTION public.allocate_next_patient_number() IS
  'Atomically allocates the next sequential patient number supporting unpadded raw integer format ({SEQ}) and zero-padded format ({PAD_SEQ}).';
COMMENT ON FUNCTION public.register_patient(text, text, integer, text, text, text, text, text, boolean, text) IS
  'Securely registers a patient with support for numerical age_years only, unparsed raw_age_input notes, manual review flag, and historical tests. Dropping older overloads guarantees unambiguous PostgREST routing.';
