-- =============================================================================
-- Migration: 20261104000000_add_visit_nonce.sql
-- Prerequisites (in order):
--   20261025000000_init_lab_system.sql
--   20261027000000_security_hardening.sql
-- Dependent migrations:
--   20261105000000_add_transactional_rpcs_and_security.sql
--
-- Purpose:
--   Add public.patient_visits.nonce and .payload_hash for idempotent
--   visit creation. Uses the three-step nullable→backfill→NOT NULL pattern
--   to handle existing rows without a failed NOT NULL constraint.
--
-- Irreversible data transformation:
--   Existing rows receive a 'legacy:<visit_id>' nonce sentinel. These
--   sentinels will NOT match any real client-issued nonce, so they do not
--   interfere with future idempotency checks.
--
-- Rollback (only safe before any real nonce is inserted):
--   DROP INDEX IF EXISTS public.uq_patient_visits_nonce;
--   ALTER TABLE public.patient_visits
--       DROP COLUMN IF EXISTS payload_hash,
--       DROP COLUMN IF EXISTS nonce;
-- =============================================================================

BEGIN;

-- Step 1: Add columns as nullable (catalog-only op, zero table scan in PG 11+)
ALTER TABLE public.patient_visits
    ADD COLUMN IF NOT EXISTS nonce        text,
    ADD COLUMN IF NOT EXISTS payload_hash text;

-- Step 2: Backfill existing rows with a deterministic, unique sentinel.
--   'legacy:<uuid>' is chosen because:
--     a) It is unique per row (UUID primary key).
--     b) It is stable across repeated migration runs.
--     c) It is clearly recognizable as a system-generated value.
UPDATE public.patient_visits
SET    nonce        = 'legacy:' || id::text,
       payload_hash = encode(sha256(('legacy:' || id::text)::bytea), 'hex')
WHERE  nonce IS NULL;

-- Step 3: Enforce NOT NULL — safe because every row now has a value.
ALTER TABLE public.patient_visits
    ALTER COLUMN nonce        SET NOT NULL,
    ALTER COLUMN payload_hash SET NOT NULL;

-- Step 4: Unique index so ON CONFLICT (nonce) works inside create_visit_with_orders().
--   Using a unique index (not a constraint) enables ON CONFLICT syntax.
CREATE UNIQUE INDEX IF NOT EXISTS uq_patient_visits_nonce
    ON public.patient_visits (nonce);

COMMIT;
