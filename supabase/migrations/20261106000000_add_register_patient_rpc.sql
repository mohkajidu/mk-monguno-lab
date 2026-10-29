-- =============================================================================
-- Migration: 20261106000000_add_register_patient_rpc.sql
-- Description: Transactional RPC for atomic patient registration
--              with duplicate detection, number allocation, and audit logging.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.register_patient(
    p_full_name text,
    p_gender text DEFAULT 'Unknown',
    p_date_of_birth date DEFAULT NULL,
    p_age_years integer DEFAULT NULL,
    p_phone text DEFAULT NULL,
    p_email text DEFAULT NULL,
    p_address text DEFAULT NULL,
    p_emergency_contact text DEFAULT NULL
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

    -- 5. Insert patient record
    INSERT INTO public.patients (
        patient_number,
        full_name,
        date_of_birth,
        age_years,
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
            'age_years',      v_new_patient.age_years
        ),
        now()
    );

    RETURN v_new_patient;
END;
$$;

-- Revoke from public, grant to authenticated staff
REVOKE ALL ON FUNCTION public.register_patient(text, text, date, integer, text, text, text, text) FROM public;
GRANT EXECUTE ON FUNCTION public.register_patient(text, text, date, integer, text, text, text, text) TO authenticated;
