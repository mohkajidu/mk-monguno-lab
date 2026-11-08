-- ==============================================================================
-- MIGRATION: 20261112000000_correct_staff_catalogue_perms_and_lifecycle.sql
-- PURPOSE: Corrective Security Migration for Staff Catalogue Permissions
--          and Per-Test Result Approval Lifecycle
--
-- Corrections Applied:
--   1. CATALOGUE INSERT POLICY: Enforces requires_approval = true on INSERT
--      for non-superusers with can_add_lab_tests permission, preventing approval bypass.
--   2. ORDER PROTECTION TRIGGER: Replaces trg_ordered_tests_snapshot with
--      trg_protect_ordered_tests. Rejects orders for pending-price (NULL) tests
--      and inactive tests. Forbids silent zero-price substitution.
--   3. TEST RESULTS UPDATE RLS: Restores authorization for clinical reviewers
--      (can_review_results) and allows result-entry staff (can_enter_results)
--      to update unreleased results. Releasing/approving approval-required tests
--      remains authoritatively governed by trg_protect_test_results_lifecycle.
--
-- Safety & Immutability:
--   - Fully idempotent (DROP POLICY IF EXISTS, CREATE POLICY, CREATE OR REPLACE).
--   - Preserves all existing tables, columns, rows, patient data, and prices.
-- ==============================================================================

BEGIN;

-- ==============================================================================
-- SECTION 1 — CATALOGUE INSERTION AUTHORIZATION (lab_tests)
-- ==============================================================================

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

COMMENT ON POLICY "lab_tests: insert policy" ON public.lab_tests IS
    'Superusers can insert any valid test. Staff with can_add_lab_tests can only propose tests in pending-price (NULL), inactive, and approval-mandated state.';


-- ==============================================================================
-- SECTION 2 — ORDERED TESTS PENDING-PRICE & INACTIVE PROTECTION TRIGGER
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

-- Safely detach previous or duplicate triggers
DROP TRIGGER IF EXISTS trg_ordered_tests_snapshot ON public.ordered_tests;
DROP TRIGGER IF EXISTS trg_protect_ordered_tests  ON public.ordered_tests;

CREATE TRIGGER trg_protect_ordered_tests
    BEFORE INSERT OR UPDATE ON public.ordered_tests
    FOR EACH ROW
    EXECUTE FUNCTION public.trg_protect_ordered_tests();


-- ==============================================================================
-- SECTION 3 — TEST RESULTS UPDATE RLS (test_results)
-- ==============================================================================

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

COMMENT ON POLICY "test_results: update policy" ON public.test_results IS
    'Allows superusers, clinical reviewers, and entry technicians (for unreleased results) to update. Status flow and approval gating are authoritatively enforced by trg_protect_test_results_lifecycle.';

COMMIT;
