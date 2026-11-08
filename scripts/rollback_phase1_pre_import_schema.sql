-- =============================================================================
-- Script: scripts/rollback_phase1_pre_import_schema.sql
-- Description:
--   Rollback script for Phase 1 (Schema & Allocator Migrations).
--   
--   WHAT THIS ROLLBACK RESTORES:
--   1. Restores ALL 10 columns of lab_settings (name, logo, address, phone, email,
--      currency symbol, next sequence, number prefix, number format, updated_at)
--      from the pre-migration backup table (_migration_backup_lab_settings).
--   2. Drops the trigram search indexes and age index created in Phase 1:
--      idx_patients_full_name_trgm, idx_patients_patient_number_trgm, idx_patients_age_years.
--   3. Reverts public.allocate_next_patient_number() to original zero-padded logic
--      with exact fallback prefix 'LAB'.
--   4. Reverts public.register_patient() RPC to original 9-parameter signature,
--      validation logic, and execute permissions.
--
--   WHAT THIS ROLLBACK DOES NOT RESTORE (EXPLICIT SCOPE LIMITS):
--   1. DOES NOT DROP added columns (raw_age_input, manual_review_required,
--      original_excel_number, historical_tests_requested) automatically to prevent
--      accidental catastrophic data destruction.
--   2. DOES NOT delete imported patient records (handled by scripts/rollback_phase2_imported_data.sql).
--   3. DOES NOT recover expunged legacy patients/visits/orders/results (handled by
--      scripts/recover_pre_deletion_clinical_state.sql).
--   4. DOES NOT touch transfer_verifications constraints (unrelated to Phase 1).
-- =============================================================================

BEGIN;

-- 1. Restore all captured columns of lab_settings from pre-migration snapshot
DO $$
DECLARE
  v_count INT;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.tables 
    WHERE table_schema = 'public' AND table_name = '_migration_backup_lab_settings'
  ) THEN
    RAISE EXCEPTION 'ROLLBACK ABORTED: Backup table public._migration_backup_lab_settings does not exist! Cannot safely restore settings without captured live state.';
  END IF;

  SELECT count(*) INTO v_count FROM public._migration_backup_lab_settings;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'ROLLBACK ABORTED: Backup table has % rows, expected exactly 1.', v_count;
  END IF;

  UPDATE public.lab_settings live
  SET lab_name              = snap.lab_name,
      lab_logo_url          = snap.lab_logo_url,
      lab_address           = snap.lab_address,
      lab_phone             = snap.lab_phone,
      lab_email             = snap.lab_email,
      currency_symbol       = snap.currency_symbol,
      next_patient_seq      = snap.next_patient_seq,
      patient_number_prefix = snap.patient_number_prefix,
      patient_number_format = snap.patient_number_format,
      updated_at            = snap.updated_at
  FROM public._migration_backup_lab_settings snap
  WHERE live.id = 'default' AND snap.id = 'default';

  RAISE NOTICE 'Restored all 10 columns of lab_settings from captured pre-migration snapshot.';
END;
$$;

-- 2. Drop trigram and b-tree indexes created in Phase 1
DROP INDEX IF EXISTS public.idx_patients_full_name_trgm;
DROP INDEX IF EXISTS public.idx_patients_patient_number_trgm;
DROP INDEX IF EXISTS public.idx_patients_age_years;

-- 3. Revert allocate_next_patient_number to original logic
CREATE OR REPLACE FUNCTION public.allocate_next_patient_number()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
declare
    v_seq    integer;
    v_prefix text;
    v_format text;
    v_year   integer;
    v_result text;
begin
    if current_staff_id() is null and coalesce(auth.role(), '') <> 'service_role' then
        raise exception 'Authentication required: active staff profile or service role required.';
    end if;

    select next_patient_seq, patient_number_prefix, patient_number_format
    into   v_seq, v_prefix, v_format
    from   public.lab_settings
    where  id = 'default'
    for update;

    if not found then
        raise exception 'Configuration error: default lab_settings row not found.';
    end if;

    v_year := extract(year from current_date)::integer;
    v_result := replace(
                    replace(
                        replace(coalesce(v_format, '{PREFIX}-{YYYY}-{SEQ}'), '{PREFIX}', coalesce(v_prefix, 'LAB')),
                        '{YYYY}', v_year::text
                    ),
                    '{SEQ}', lpad(v_seq::text, 4, '0')
                );

    update public.lab_settings
    set    next_patient_seq = v_seq + 1,
           updated_at       = timezone('utc', now())
    where  id = 'default';

    return v_result;
end;
$$;

-- 4. Revert register_patient() RPC to original 9-argument signature
DROP FUNCTION IF EXISTS public.register_patient(text, text, integer, text, text, text, text, text, boolean, text);
DROP FUNCTION IF EXISTS public.register_patient(text, text, date, integer, text, text, text, text, text, boolean, text);
DROP FUNCTION IF EXISTS public.register_patient(text, text, date, integer, text, text, text, text, text, boolean, text, text);

CREATE OR REPLACE FUNCTION public.register_patient(
    p_full_name text,
    p_gender text DEFAULT 'Unknown',
    p_date_of_birth date DEFAULT NULL,
    p_age_years integer DEFAULT NULL,
    p_phone text DEFAULT NULL,
    p_email text DEFAULT NULL,
    p_address text DEFAULT NULL,
    p_emergency_contact text DEFAULT NULL,
    p_age_category text DEFAULT NULL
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
    v_staff_id := public.current_staff_id();
    IF v_staff_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required: caller must have an active staff profile.'
            USING ERRCODE = '42501';
    END IF;

    SELECT full_name INTO v_staff_name
    FROM public.staff_profiles
    WHERE id = v_staff_id;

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

    IF p_age_category IS NOT NULL AND p_age_category NOT IN ('Adult', 'Child') THEN
        RAISE EXCEPTION 'Invalid age category. Allowed values: Adult, Child.'
            USING ERRCODE = '22023';
    END IF;

    v_norm_name := lower(trim(p_full_name));
    v_norm_phone := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');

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

    v_patient_number := public.allocate_next_patient_number();

    INSERT INTO public.patients (
        patient_number,
        full_name,
        date_of_birth,
        age_years,
        age_category,
        gender,
        phone,
        email,
        address,
        emergency_contact,
        created_by,
        created_at,
        updated_at
    ) VALUES (
        v_patient_number,
        trim(p_full_name),
        p_date_of_birth,
        p_age_years,
        p_age_category,
        coalesce(p_gender, 'Unknown'),
        nullif(trim(p_phone), ''),
        nullif(trim(p_email), ''),
        nullif(trim(p_address), ''),
        nullif(trim(p_emergency_contact), ''),
        v_staff_id,
        timezone('utc', now()),
        timezone('utc', now())
    )
    RETURNING * INTO v_new_patient;

    INSERT INTO public.audit_logs (
        id,
        action,
        entity_type,
        entity_id,
        staff_id,
        staff_name,
        new_values,
        created_at
    ) VALUES (
        gen_random_uuid(),
        'REGISTER_PATIENT',
        'patients',
        v_new_patient.id::text,
        v_staff_id,
        v_staff_name,
        jsonb_build_object(
            'patient_number', v_new_patient.patient_number,
            'full_name', v_new_patient.full_name,
            'age_years', v_new_patient.age_years,
            'gender', v_new_patient.gender,
            'phone', v_new_patient.phone,
            'age_category', v_new_patient.age_category
        ),
        timezone('utc', now())
    );

    RETURN v_new_patient;
END;
$$;

REVOKE ALL ON FUNCTION public.register_patient(text, text, date, integer, text, text, text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.register_patient(text, text, date, integer, text, text, text, text, text) FROM anon;
GRANT EXECUTE ON FUNCTION public.register_patient(text, text, date, integer, text, text, text, text, text) TO authenticated, service_role;

-- 5. Revert fn_protect_payment_immutability to original strict production definition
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

DROP TABLE IF EXISTS internal.payment_detachment_authorizations;

-- 6. SAFETY NOTICE ON COLUMNS:
-- Columns raw_age_input, manual_review_required, original_excel_number, historical_tests_requested
-- are deliberately NOT DROPPED automatically to prevent catastrophic data destruction.
-- If explicit column removal is authorized, execute manually:
-- ALTER TABLE public.patients 
--   DROP COLUMN IF EXISTS raw_age_input, 
--   DROP COLUMN IF EXISTS manual_review_required, 
--   DROP COLUMN IF EXISTS original_excel_number,
--   DROP COLUMN IF EXISTS historical_tests_requested;

COMMIT;
