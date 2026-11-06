-- ==============================================================================
-- MIGRATION: 20261113000000_enforce_test_results_draft_ownership.sql
-- PURPOSE: P1 Security Correction — Enforce per-technician draft ownership on
--          the test_results UPDATE RLS policy.
--
-- Background:
--   Migrations 20261111000000 and 20261112000000 reintroduced a technician
--   UPDATE branch that permitted any staff member with can_enter_results = true
--   to overwrite unreleased draft results entered by any other staff member via
--   direct Supabase REST API, without an ownership check.
--
--   The INSERT policy ("test_results: entry staff inserts own") already enforces
--   performed_by = current_staff_id() on creation.  This migration makes the
--   UPDATE policy consistent with that INSERT policy by requiring the same
--   ownership constraint for the technician branch.
--
-- Policy Semantics After This Migration:
--   - Superusers:        May update any result regardless of status or owner.
--   - Clinical Reviewers (can_review_results): May update any result in any
--     unreleased status (needed to approve, reject, release results they
--     did not originally enter).
--   - Entry Technicians (can_enter_results):  May update only results they
--     originally entered (performed_by = current_staff_id()), and only while
--     the result is in 'draft' or 'submitted_for_review' status.
--
-- Status Guard Change:
--   The previous policy used "status <> 'released'", which would allow
--   technicians to touch 'approved' results.  The trigger
--   (trg_protect_test_results_lifecycle) already blocks that at runtime, but
--   defence-in-depth requires the USING clause itself to be restrictive.
--   The new technician branch uses "status IN ('draft', 'submitted_for_review')"
--   to match the lifecycle states a technician is permitted to edit.
--
-- Unaffected Objects:
--   - SELECT policy ("test_results: active staff reads")
--   - INSERT policy ("test_results: entry staff inserts own")
--   - DELETE policy ("test_results: no api delete")
--   - All triggers (trg_test_results_lifecycle, trg_protect_test_results_lifecycle)
--   - All other tables, functions, sequences, or historical data.
--
-- Safety:
--   - Fully idempotent: DROP POLICY IF EXISTS before CREATE POLICY.
--   - Safe to run after 20261111000000 and 20261112000000.
--   - No data modifications.  No TRUNCATE, DROP TABLE, or DROP COLUMN.
--   - Cannot accidentally loosen any other policy.
-- ==============================================================================

BEGIN;

-- ==============================================================================
-- SECTION 1 — REPLACE test_results UPDATE POLICY WITH OWNERSHIP ENFORCEMENT
-- ==============================================================================

-- Drop every known historical name for this policy (defensive idempotency).
-- These names were used across migrations 20261027, 20261109, 20261111, 20261112.
DROP POLICY IF EXISTS "test_results: capable staff updates" ON public.test_results;
DROP POLICY IF EXISTS "test_results: superuser updates"     ON public.test_results;
DROP POLICY IF EXISTS "test_results: update policy"         ON public.test_results;

CREATE POLICY "test_results: update policy"
    ON public.test_results
    FOR UPDATE
    TO authenticated
    USING (
        public.is_superuser()
        OR public.can_review_results()
        OR (
            public.can_enter_results()
            AND status IN ('draft', 'submitted_for_review')
            AND performed_by = public.current_staff_id()
        )
    )
    WITH CHECK (
        public.is_superuser()
        OR public.can_review_results()
        OR (
            public.can_enter_results()
            AND performed_by = public.current_staff_id()
        )
    );

COMMENT ON POLICY "test_results: update policy" ON public.test_results IS
    'Superusers and clinical reviewers may update any result. '
    'Entry technicians (can_enter_results) may only update results they '
    'originally entered (performed_by = current_staff_id()) and only while '
    'the result is in draft or submitted_for_review status. '
    'Status lifecycle gating and approval enforcement remain authoritatively '
    'handled by trg_protect_test_results_lifecycle.';

COMMIT;
