-- =============================================================================
-- Migration: 20261109000000_client_requirements_hardening.sql
-- Description: Client Requirements Security & Schema Hardening:
--              1. Add age_category column to patients (preserves historical age_years)
--              2. Update register_patient RPC with p_age_category support
--              3. Restrict patients UPDATE policy to superusers only
--              4. Restrict test_results UPDATE policy to superusers only
--              5. Restrict amend_released_result RPC to superusers only
-- =============================================================================

BEGIN;

-- 1. Add age_category column to patients table
ALTER TABLE public.patients
    ADD COLUMN IF NOT EXISTS age_category text CHECK (age_category IN ('Adult', 'Child'));

COMMENT ON COLUMN public.patients.age_category IS 'Classification of patient as Adult or Child. Preserves legacy age_years intact.';

-- 2. Update register_patient RPC to support age_category
-- Drop existing function signatures to avoid ambiguity
DROP FUNCTION IF EXISTS public.register_patient(text, text, date, integer, text, text, text, text);
DROP FUNCTION IF EXISTS public.register_patient(text, text, date, integer, text, text, text, text, text);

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

    IF p_age_category IS NOT NULL AND p_age_category NOT IN ('Adult', 'Child') THEN
        RAISE EXCEPTION 'Invalid age category. Allowed values: Adult, Child.'
            USING ERRCODE = '22023';
    END IF;

    -- 3. Duplicate checks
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

    -- 4. Atomically allocate next patient number
    v_patient_number := public.allocate_next_patient_number();

    -- 5. Insert patient record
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
        now(),
        now()
    )
    RETURNING * INTO v_new_patient;

    -- 6. Audit log entry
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
            'full_name',      v_new_patient.full_name,
            'phone',          v_new_patient.phone,
            'gender',         v_new_patient.gender,
            'age_years',      v_new_patient.age_years,
            'age_category',   v_new_patient.age_category
        ),
        now()
    );

    RETURN v_new_patient;
END;
$$;

REVOKE ALL ON FUNCTION public.register_patient(
    text, text, date, integer, text, text, text, text, text
) FROM PUBLIC;

REVOKE ALL ON FUNCTION public.register_patient(
    text, text, date, integer, text, text, text, text, text
) FROM anon;

GRANT EXECUTE ON FUNCTION public.register_patient(
    text, text, date, integer, text, text, text, text, text
) TO authenticated, service_role;

-- 3. Restrict patients UPDATE policy to superusers only
DROP POLICY IF EXISTS "patients: active staff updates" ON public.patients;
DROP POLICY IF EXISTS "patients: superuser updates" ON public.patients;

CREATE POLICY "patients: superuser updates" ON public.patients
    FOR UPDATE
    TO authenticated
    USING (is_superuser())
    WITH CHECK (is_superuser());

-- 4. Restrict test_results UPDATE policy to superusers only
DROP POLICY IF EXISTS "test_results: capable staff updates" ON public.test_results;
DROP POLICY IF EXISTS "test_results: superuser updates" ON public.test_results;

CREATE POLICY "test_results: superuser updates" ON public.test_results
    FOR UPDATE
    TO authenticated
    USING (is_superuser())
    WITH CHECK (is_superuser());

-- 5. Restrict amend_released_result RPC to superusers only
CREATE OR REPLACE FUNCTION public.amend_released_result(
    p_result_id uuid,
    p_new_value text,
    p_reason    text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_staff_id    uuid;
    v_staff_name  text;
    v_old_value   text;
    v_status      text;
    v_rev_seq     integer;
    v_revision_id uuid;
BEGIN
    v_staff_id := public.current_staff_id();
    IF v_staff_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required.'
            USING ERRCODE = '42501';
    END IF;

    -- Enforce superuser-only authorization for clinical amendments
    IF NOT public.is_superuser() THEN
        RAISE EXCEPTION 'Unauthorized: Only superusers may amend released clinical results.'
            USING ERRCODE = '42501';
    END IF;

    IF p_reason IS NULL OR trim(p_reason) = '' THEN
        RAISE EXCEPTION 'Amendment reason is required.'
            USING ERRCODE = '22023';
    END IF;

    SELECT full_name INTO v_staff_name
    FROM   public.staff_profiles
    WHERE  id = v_staff_id;

    SELECT result_value, status
    INTO   v_old_value, v_status
    FROM   public.test_results
    WHERE  id = p_result_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Test result % not found.', p_result_id
            USING ERRCODE = 'P0002';
    END IF;

    IF v_status <> 'released' THEN
        RAISE EXCEPTION 'Only released clinical results require formal amendment. Current status: %', v_status
            USING ERRCODE = '22023';
    END IF;

    SELECT coalesce(max(revision_number), 0) + 1
    INTO   v_rev_seq
    FROM   public.result_revisions
    WHERE  test_result_id = p_result_id;

    v_revision_id := gen_random_uuid();
    INSERT INTO public.result_revisions (
        id, test_result_id, revision_number, previous_value,
        new_value, reason_for_amendment, amended_by, amender_name,
        created_at
    ) VALUES (
        v_revision_id, p_result_id, v_rev_seq, v_old_value,
        p_new_value, p_reason, v_staff_id, v_staff_name,
        now()
    );

    -- Update result value in test_results table
    UPDATE public.test_results
    SET    result_value = p_new_value,
           updated_at   = now()
    WHERE  id = p_result_id;

    -- Audit trail
    INSERT INTO public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name,
        old_values, new_values, created_at
    ) VALUES (
        gen_random_uuid(), 'AMEND_CLINICAL_RESULT', 'test_results', p_result_id::text,
        v_staff_id, v_staff_name,
        jsonb_build_object('result_value', v_old_value),
        jsonb_build_object('result_value', p_new_value, 'reason', p_reason, 'revision_id', v_revision_id),
        now()
    );

    RETURN v_revision_id;
END;
$$;

REVOKE ALL ON FUNCTION public.amend_released_result(
    uuid, text, text
) FROM PUBLIC;

REVOKE ALL ON FUNCTION public.amend_released_result(
    uuid, text, text
) FROM anon;

GRANT EXECUTE ON FUNCTION public.amend_released_result(
    uuid, text, text
) TO authenticated, service_role;

COMMIT;
