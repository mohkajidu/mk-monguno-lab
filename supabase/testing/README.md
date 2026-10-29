# MK MONGUNO DIAGNOSTIC LABORATORY — Isolated Database Testing Suite

This directory contains the automated preflight checks, security test harnesses, and concurrency test protocols for verifying the database security migrations on an **isolated Supabase development project**.

---

## ⚠️ CRITICAL SAFETY NOTICE

1. **NEVER run these scripts against a production database or any database containing real clinical/patient data.**
2. **Confirm environment isolation:** All scripts in this directory are designed for a dedicated, disposable Supabase test project created exclusively for validation.
3. **Operator Verification Mandatory:** A database with zero patient records is a prerequisite, but zero records alone does NOT prove a project is disposable. Always verify that the **Project Ref** in your browser URL matches your intended sandbox project before running queries.
4. **No credentials:** Do not commit API keys, connection strings, or service role secrets into this repository.

---

## Directory Contents

| File | Purpose | Execution Environment |
| :--- | :--- | :--- |
| [`01_preflight.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/testing/01_preflight.sql) | Verifies schema completeness, snapshot columns, triggers, and execution grants | Supabase Web SQL Editor (Read-Only) |
| [`02_security_tests.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/testing/02_security_tests.sql) | Transaction-wrapped test suite validating 13 core security invariants and RLS | Supabase Web SQL Editor (Synthetic Fixtures) |
| [`03_concurrency_test_plan.md`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/testing/03_concurrency_test_plan.md) | Multi-session test plan for testing race conditions across two connections | **Two persistent `psql` CLI or GUI sessions** (Not Web SQL Editor) |

## Execution Contexts & Testing Boundaries

It is critical to distinguish between the five testing levels in this package:
1. **Static Validation (Code Review):** Verifies syntax, table dependencies, lock ordering, and assertion logic without database execution.
2. **Database Owner Context (SQL Editor):** Runs as `postgres`. Tests table integrity triggers, constraints, and `SECURITY DEFINER` RPCs (`record_lab_payment`, `cancel_lab_payment`). Note that table owners bypass RLS policies by default in PostgreSQL.
3. **Simulated Authenticated Context (`SET LOCAL ROLE authenticated`):** Switched temporarily within [`02_security_tests.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/testing/02_security_tests.sql) to test PostgreSQL RLS policy evaluation directly inside the database engine.
4. **End-to-End Client API Context (Phase 2):** Tests real HTTP requests via `@supabase/supabase-js`, validating JWT signatures, PostgREST table schema grants, and API Gateway headers. (Direct SQL testing does not replace client integration testing).
5. **Persistent Multi-Session Context (`psql`):** Required by [`03_concurrency_test_plan.md`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/testing/03_concurrency_test_plan.md) to hold open row locks and transaction-scoped advisory locks simultaneously.

---

## Migration Re-run Behavior & Recovery Rules

1. **Initial Migration ([`20261025000000_init_lab_system.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/migrations/20261025000000_init_lab_system.sql)):**
   - **NOT SAFE TO RE-RUN:** The initial migration creates baseline RLS policies using `CREATE POLICY` without `DROP POLICY IF EXISTS`. Attempting to run it a second time on an already initialized database will fail with `policy already exists`.
   - **Rule:** Apply this migration **exactly once** to a clean database with an empty `public` schema.
2. **Hardening Migration ([`20261027000000_security_hardening.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/migrations/20261027000000_security_hardening.sql)):**
   - Uses idempotent DDL (`ADD COLUMN IF NOT EXISTS`, `CREATE OR REPLACE FUNCTION`, `DROP TRIGGER IF EXISTS`, and `DROP POLICY IF EXISTS`).
   - However, for consistent baseline testing, apply sequentially **once** following the initial migration.
3. **Partial-Failure Recovery Procedure:**
   - **DO NOT execute `DROP SCHEMA public CASCADE; CREATE SCHEMA public;` as a general recovery recommendation.** Running destructive cascading drops can destroy unrelated extensions, schema objects, custom configurations, and operational data.
   - **Stop testing immediately** if a migration statement fails.
   - **Do not rerun the initial migration** or manually delete schema objects without full forensic inspection.
   - **Preserve the error output** and inspect which specific statements succeeded before the failure.
   - **For a genuinely disposable, dedicated sandbox:** Prefer deleting and recreating the test project, or use a carefully reviewed, project-specific recovery procedure.
   - **NEVER reset, cascade-drop, or alter the schema** of the existing project or any database containing real operational or clinical data.

---

## Step-by-Step Test Execution Workflow

### Step 1: Provision a Dedicated Test Project in Supabase
1. Log in to [Supabase Dashboard](https://supabase.com/dashboard).
2. Click **New project** (select your development/testing organisation).
3. Enter:
   - **Name:** `mk-monguno-lab-test-sandbox`
   - **Database Password:** (Generate and securely store a temporary password)
   - **Region:** Closest available region
   - **Pricing Plan:** Free tier
4. Wait for database provisioning to complete (status: **Active**).
5. Note the **Project Ref** in the URL (e.g., `https://supabase.com/dashboard/project/<project-ref>`).

### Step 2: Apply Migrations Sequentially (Once Only)
In the Supabase Dashboard, navigate to the **SQL Editor**:
1. **Migration 1 (Baseline Schema):**
   - Copy the complete contents of [`supabase/migrations/20261025000000_init_lab_system.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/migrations/20261025000000_init_lab_system.sql).
   - Paste into a new query window and click **Run**.
   - Verify: `Success. No rows returned.`
2. **Migration 2 (Security Hardening):**
   - Copy the complete contents of [`supabase/migrations/20261027000000_security_hardening.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/migrations/20261027000000_security_hardening.sql).
   - Paste into a new query window and click **Run**.
   - Verify: `Success. No rows returned.`

### Step 3: Run Preflight Checks (`01_preflight.sql`)
1. Open a new SQL Editor query tab.
2. Paste the contents of [`01_preflight.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/testing/01_preflight.sql) and click **Run**.
3. Confirm:
   - Check 1: Patient count is 0.
   - Check 2: All 14 tables report `status = 'EXISTS'` and `rls_status = 'ENABLED'`.
   - Check 3: All 10 snapshot columns report `status = 'PRESENT'`.
   - Check 4: All 7 security triggers report `trigger_status = 'ACTIVE'`.
   - Check 5: `provision_initial_superuser` shows `SAFE` for `public`, `anon`, and `authenticated`.
   - Check 6: Operational RPCs show `anon_status = 'SAFE'` and `authenticated_status = 'SAFE'`.

### Step 4: Run the Transactional Security Test Suite (`02_security_tests.sql`)
1. Open a new SQL Editor query tab.
2. Paste the contents of [`02_security_tests.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/testing/02_security_tests.sql) and click **Run**.
3. Inspect the resulting output messages. Every test case must report `[PASS] Test X: ...` followed by:
   ```text
   SECURITY TEST SUITE COMPLETED SUCCESSFULLY: ALL INVARIANTS ENFORCED
   ```

### Step 5: Execute Interactive Concurrency Tests
1. **DO NOT USE THE WEB SQL EDITOR.**
2. Follow the instructions in [`03_concurrency_test_plan.md`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/testing/03_concurrency_test_plan.md).
3. Connect two terminal windows using `psql` to your Supabase project's connection string (found in **Project Settings > Database > Connection string > URI**).
4. Run the staggered commands to verify row-lock serialization, overpayment blocking, and advisory lock serialization.

### Step 6: Post-Testing Teardown
Once testing is concluded, go to **Project Settings > General** in your Supabase dashboard and delete or pause the temporary `mk-monguno-lab-test-sandbox` project.
