-- ==============================================================================
-- MIGRATION: 20261111000000_staff_catalogue_perms_and_result_approval.sql
-- PURPOSE: Implement Staff Catalogue Permissions (can_add_lab_tests)
--          and Per-Test Result Approval Configuration (requires_approval)
--
-- Security & Safety:
--   1. Adds can_add_lab_tests boolean to staff_profiles (defaults to false).
--   2. Adds requires_approval boolean to lab_tests (defaults to true).
--   3. Relaxes lab_tests.current_price NOT NULL constraint to allow safe
--      NULL pending-price state for staff-created tests.
--   4. RLS on lab_tests: staff with can_add_lab_tests can insert catalogue
--      entries with current_price IS NULL and is_active = false only.
--   5. Price updates on lab_tests remain strictly superuser-only.
--   6. Orders cannot be created for tests with NULL price or inactive status.
--   7. Updates trg_protect_test_results_lifecycle to enforce per-test approval:
--      - Tests with requires_approval = true mandate approval before release.
--      - Tests with requires_approval = false permit direct release by
--        authorized staff with can_enter_results.
-- ==============================================================================

BEGIN;

-- ==============================================================================
-- SECTION 1 — STAFF CATALOGUE PERMISSION (can_add_lab_tests)
-- ==============================================================================

-- 1. Add can_add_lab_tests column to staff_profiles
ALTER TABLE public.staff_profiles
    ADD COLUMN IF NOT EXISTS can_add_lab_tests boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN public.staff_profiles.can_add_lab_tests IS
    'When true, staff member is permitted to create new catalogue tests in pending-price state.';

-- 2. Helper function to check if active caller has catalogue addition permission
CREATE OR REPLACE FUNCTION public.can_add_lab_tests()
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
    RETURN EXISTS (
        SELECT 1
        FROM public.staff_profiles
        WHERE auth_user_id = auth.uid()
          AND is_active = true
          AND (can_add_lab_tests = true OR role = 'superuser')
    );
END;
$$;

REVOKE ALL ON FUNCTION public.can_add_lab_tests() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.can_add_lab_tests() FROM anon;
GRANT EXECUTE ON FUNCTION public.can_add_lab_tests() TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_add_lab_tests() TO service_role;


-- ==============================================================================
-- SECTION 2 — LAB TESTS SCHEMA & RLS ADJUSTMENTS
-- ==============================================================================

-- 1. Add requires_approval column to lab_tests (defaults to true)
ALTER TABLE public.lab_tests
    ADD COLUMN IF NOT EXISTS requires_approval boolean NOT NULL DEFAULT true;

COMMENT ON COLUMN public.lab_tests.requires_approval IS
    'When true, results require clinical supervisor approval before release. When false, authorized staff can release directly.';

-- 2. Allow current_price to be NULL for staff-created pending-price tests
ALTER TABLE public.lab_tests
    ALTER COLUMN current_price DROP NOT NULL;

ALTER TABLE public.lab_tests
    DROP CONSTRAINT IF EXISTS lab_tests_current_price_check;

ALTER TABLE public.lab_tests
    ADD CONSTRAINT lab_tests_current_price_check CHECK (current_price IS NULL OR current_price >= 0);

-- 3. RLS Policies on lab_tests
DROP POLICY IF EXISTS "lab_tests: superuser inserts" ON public.lab_tests;
DROP POLICY IF EXISTS "lab_tests: insert policy"     ON public.lab_tests;

CREATE POLICY "lab_tests: insert policy"
    ON public.lab_tests FOR INSERT
    TO authenticated
    WITH CHECK (
        public.is_superuser()
        OR (
            public.can_add_lab_tests()
            AND current_price IS NULL
            AND is_active = false
            AND requires_approval = true
        )
    );

-- Keep UPDATE strictly superuser only (no staff update policy)
DROP POLICY IF EXISTS "lab_tests: superuser updates" ON public.lab_tests;
DROP POLICY IF EXISTS "lab_tests: update policy"     ON public.lab_tests;

CREATE POLICY "lab_tests: superuser updates"
    ON public.lab_tests FOR UPDATE
    TO authenticated
    USING  (public.is_superuser())
    WITH CHECK (public.is_superuser());


-- ==============================================================================
-- SECTION 3 — ORDER PROTECTION: BLOCK PENDING-PRICE AND INACTIVE TESTS
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.trg_protect_ordered_tests()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_price  numeric(14,2);
    v_code   text;
    v_name   text;
    v_active boolean;
BEGIN
    IF TG_OP = 'INSERT' THEN
        SELECT current_price, code, name, is_active
        INTO   v_price, v_code, v_name, v_active
        FROM   public.lab_tests
        WHERE  id = NEW.test_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Referenced laboratory test % does not exist.', NEW.test_id;
        END IF;

        IF v_price IS NULL THEN
            RAISE EXCEPTION 'Cannot order laboratory test % (%) because its price is pending administrator approval.', v_code, v_name;
        END IF;

        IF NOT v_active THEN
            RAISE EXCEPTION 'Cannot order inactive laboratory test % (%).', v_code, v_name;
        END IF;

        NEW.price_snapshot := v_price;
        NEW.test_code      := v_code;
        NEW.test_name      := v_name;
        IF NEW.status IS NULL THEN
            NEW.status := 'pending';
        END IF;
        RETURN NEW;
    END IF;

    IF TG_OP = 'UPDATE' THEN
        IF OLD.price_snapshot IS DISTINCT FROM NEW.price_snapshot THEN
            RAISE EXCEPTION 'Modification of price_snapshot is prohibited once an order is created.';
        END IF;
        IF OLD.test_id IS DISTINCT FROM NEW.test_id OR OLD.visit_id IS DISTINCT FROM NEW.visit_id THEN
            RAISE EXCEPTION 'Reassigning test_id or visit_id on an existing order is prohibited.';
        END IF;
        RETURN NEW;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ordered_tests_snapshot ON public.ordered_tests;
DROP TRIGGER IF EXISTS trg_protect_ordered_tests  ON public.ordered_tests;

CREATE TRIGGER trg_protect_ordered_tests
    BEFORE INSERT OR UPDATE ON public.ordered_tests
    FOR EACH ROW
    EXECUTE FUNCTION public.trg_protect_ordered_tests();


-- ==============================================================================
-- SECTION 4 — PER-TEST RESULT APPROVAL LIFECYCLE TRIGGER
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.trg_protect_test_results_lifecycle()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_is_reviewer       boolean;
    v_can_enter         boolean;
    v_staff_id          uuid;
    v_staff_name        text;
    v_requires_approval boolean;
BEGIN
    v_is_reviewer := public.can_review_results();
    v_can_enter   := public.can_enter_results();
    v_staff_id    := public.current_staff_id();

    -- Determine whether the ordered test mandates approval
    SELECT coalesce(lt.requires_approval, true)
    INTO   v_requires_approval
    FROM   public.ordered_tests ot
    JOIN   public.lab_tests lt ON lt.id = ot.test_id
    WHERE  ot.id = NEW.ordered_test_id;

    IF v_requires_approval IS NULL THEN
        v_requires_approval := true;
    END IF;

    -- 1. Prevent silent tampering with or regression of released results
    IF TG_OP = 'UPDATE' AND OLD.status = 'released' THEN
        IF OLD.status IS DISTINCT FROM NEW.status THEN
            RAISE EXCEPTION 'Status regression or modification of released clinical results is prohibited.'
                USING ERRCODE = '42501';
        END IF;
        IF OLD.result_value IS DISTINCT FROM NEW.result_value THEN
            IF current_user IN ('authenticated', 'anon', 'public') OR
               (session_user IN ('authenticated', 'anon') AND current_user = session_user) THEN
                RAISE EXCEPTION 'Released clinical results cannot be modified directly. Use amend_released_result() with an audit reason.'
                    USING ERRCODE = '42501';
            END IF;
            IF NOT v_is_reviewer THEN
                RAISE EXCEPTION 'Unauthorized: Only clinical review personnel or superusers may amend released results.'
                    USING ERRCODE = '42501';
            END IF;
        END IF;
        NEW.reviewed_by   := OLD.reviewed_by;
        NEW.reviewer_name := OLD.reviewer_name;
        NEW.approved_at   := OLD.approved_at;
        NEW.released_by   := OLD.released_by;
        NEW.releaser_name := OLD.releaser_name;
        NEW.released_at   := OLD.released_at;
        RETURN NEW;
    END IF;

    -- 2. Protect approved results from modification or regression by non-reviewers
    IF TG_OP = 'UPDATE' AND OLD.status = 'approved' THEN
        IF NOT v_is_reviewer THEN
            RAISE EXCEPTION 'Unauthorized: Results in approved status cannot be modified or regressed by entry staff.'
                USING ERRCODE = '42501';
        END IF;
        IF NEW.status NOT IN ('approved', 'released', 'rejected') THEN
            RAISE EXCEPTION 'Invalid status transition: approved results may only transition to released or rejected.'
                USING ERRCODE = '22023';
        END IF;

        IF NEW.status = 'approved' AND OLD.result_value IS DISTINCT FROM NEW.result_value THEN
            IF v_staff_id IS NULL THEN
                RAISE EXCEPTION 'Authentication required: active staff profile not found.' USING ERRCODE = '42501';
            END IF;
            SELECT full_name INTO v_staff_name FROM public.staff_profiles WHERE id = v_staff_id;

            NEW.reviewed_by   := v_staff_id;
            NEW.reviewer_name := v_staff_name;
            NEW.approved_at   := now();

            INSERT INTO public.audit_logs (
                id, action, entity_type, entity_id, staff_id, staff_name,
                old_values, new_values, created_at
            ) VALUES (
                gen_random_uuid(), 'UPDATE_APPROVED_RESULT', 'test_results', NEW.id::text,
                v_staff_id, v_staff_name,
                jsonb_build_object('result_value', OLD.result_value),
                jsonb_build_object('result_value', NEW.result_value),
                now()
            );
        END IF;
    END IF;

    -- 3. Protect submitted_for_review results
    IF TG_OP = 'UPDATE' AND OLD.status = 'submitted_for_review' AND NOT v_is_reviewer THEN
        -- If requires_approval is false and authorized staff is releasing, allow transition to released
        IF v_requires_approval OR NEW.status <> 'released' THEN
            IF OLD.result_value IS DISTINCT FROM NEW.result_value OR
               (NEW.status IS DISTINCT FROM OLD.status AND NEW.status <> 'draft') THEN
                RAISE EXCEPTION 'Results submitted for clinical review cannot be modified by entry staff until reviewed.'
                    USING ERRCODE = '42501';
            END IF;
        END IF;
    END IF;

    -- 4. Status Transition to 'approved'
    IF NEW.status = 'approved' AND (TG_OP = 'INSERT' OR OLD.status <> 'approved') THEN
        IF NOT v_is_reviewer THEN
            RAISE EXCEPTION 'Unauthorized: Only clinical review personnel or superusers can approve results.'
                USING ERRCODE = '42501';
        END IF;
        IF v_staff_id IS NULL THEN
            RAISE EXCEPTION 'Authentication required: active staff profile not found.' USING ERRCODE = '42501';
        END IF;
        SELECT full_name INTO v_staff_name FROM public.staff_profiles WHERE id = v_staff_id;

        NEW.reviewed_by   := v_staff_id;
        NEW.reviewer_name := v_staff_name;
        NEW.approved_at   := now();
        NEW.released_by   := null;
        NEW.releaser_name := null;
        NEW.released_at   := null;
    END IF;

    -- 5. Status Transition to 'released'
    IF NEW.status = 'released' AND (TG_OP = 'INSERT' OR OLD.status <> 'released') THEN
        IF v_staff_id IS NULL THEN
            RAISE EXCEPTION 'Authentication required: active staff profile not found.' USING ERRCODE = '42501';
        END IF;
        SELECT full_name INTO v_staff_name FROM public.staff_profiles WHERE id = v_staff_id;

        IF v_requires_approval THEN
            -- Mandatory approval required before release; only reviewers/superusers can release
            IF NOT v_is_reviewer THEN
                RAISE EXCEPTION 'Unauthorized: Only clinical review personnel or superusers can release results for tests requiring approval.'
                    USING ERRCODE = '42501';
            END IF;
            IF TG_OP = 'UPDATE' AND OLD.status <> 'approved' THEN
                RAISE EXCEPTION 'Invalid status transition: results requiring approval must be approved before being released. Current status: %', OLD.status
                    USING ERRCODE = '22023';
            END IF;
            IF TG_OP = 'INSERT' THEN
                RAISE EXCEPTION 'Cannot directly release a result on insert for tests requiring administrator approval.'
                    USING ERRCODE = '22023';
            END IF;

            NEW.reviewed_by   := OLD.reviewed_by;
            NEW.reviewer_name := OLD.reviewer_name;
            NEW.approved_at   := OLD.approved_at;
            NEW.released_by   := v_staff_id;
            NEW.releaser_name := v_staff_name;
            NEW.released_at   := now();
        ELSE
            -- Direct release allowed for authorized staff with can_enter_results or reviewers
            IF NOT (v_can_enter OR v_is_reviewer) THEN
                RAISE EXCEPTION 'Unauthorized: Staff without result-entry permission cannot release results.'
                    USING ERRCODE = '42501';
            END IF;

            NEW.reviewed_by   := null;
            NEW.reviewer_name := null;
            NEW.approved_at   := null;
            NEW.released_by   := v_staff_id;
            NEW.releaser_name := v_staff_name;
            NEW.released_at   := now();
        END IF;
    END IF;

    -- 6. Cleansing for draft, submitted_for_review, rejected states
    IF NEW.status IN ('draft', 'submitted_for_review', 'rejected') THEN
        NEW.reviewed_by   := null;
        NEW.reviewer_name := null;
        NEW.approved_at   := null;
        NEW.released_by   := null;
        NEW.releaser_name := null;
        NEW.released_at   := null;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_test_results_lifecycle ON public.test_results;
CREATE TRIGGER trg_test_results_lifecycle
    BEFORE INSERT OR UPDATE ON public.test_results
    FOR EACH ROW
    EXECUTE FUNCTION public.trg_protect_test_results_lifecycle();


-- ==============================================================================
-- SECTION 5 — TEST RESULTS RLS POLICIES
-- ==============================================================================

-- 1. Insert Policy
DROP POLICY IF EXISTS "test_results: entry staff inserts own" ON public.test_results;
CREATE POLICY "test_results: entry staff inserts own"
    ON public.test_results FOR INSERT
    TO authenticated
    WITH CHECK (
        public.can_enter_results()
        AND performed_by = public.current_staff_id()
        AND (
            status IN ('draft', 'submitted_for_review')
            OR (
                status = 'released'
                AND NOT (
                    SELECT coalesce(lt.requires_approval, true)
                    FROM public.ordered_tests ot
                    JOIN public.lab_tests lt ON lt.id = ot.test_id
                    WHERE ot.id = ordered_test_id
                )
            )
        )
    );

-- 2. Update Policy
DROP POLICY IF EXISTS "test_results: superuser updates"     ON public.test_results;
DROP POLICY IF EXISTS "test_results: capable staff updates" ON public.test_results;
DROP POLICY IF EXISTS "test_results: update policy"         ON public.test_results;

CREATE POLICY "test_results: update policy"
    ON public.test_results FOR UPDATE
    TO authenticated
    USING (
        public.is_superuser()
        OR public.can_review_results()
        OR (
            public.can_enter_results()
            AND status <> 'released'
        )
    )
    WITH CHECK (
        public.is_superuser()
        OR public.can_review_results()
        OR public.can_enter_results()
    );

COMMIT;
