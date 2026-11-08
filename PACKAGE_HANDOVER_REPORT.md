# MK Monguno Medical Laboratory — Technical Handover Report

**Date:** 8 November 2026  
**Document Status:** Technical Handover Specification for Independent Audit & Correction  
**Project Location:** `C:\Users\MOHAMMED KAJIDU\Downloads\MK MONGUNO LAB`  
**Package Name:** `MK_MONGUNO_LAB_COMPLETE_MIGRATION_AUDIT_PACKAGE.zip`  
**Audit Purpose:** Comprehensive collection of project source files, migration scripts, application code, test harnesses, and historical audit reports for independent technical audit and pre-deployment correction.

> [!WARNING]
> **READ-ONLY HANDOVER NOTICE:**
> The inclusion of SQL scripts, migrations, and test suites in this package is for independent evaluation and correction ONLY. Zero production execution is authorized. Do not claim or assume that SQL scripts are safe, bug-free, or production-ready merely because they exist in the repository.

---

## 1. Project Directory and Technology Stack

- **Working Directory:** `C:\Users\MOHAMMED KAJIDU\Downloads\MK MONGUNO LAB`
- **Application Architecture:** Single-page laboratory information system (LIS) with offline resilience, atomic RPC transactions, and multi-role access control.
- **Frontend Stack:**
  - React 18.3.1 (TypeScript 5.5.3)
  - Vite 5.4.2 bundler
  - Tailwind CSS 3.4.1 for responsive clinical UI
  - Lucide React 0.344.0 (clinical and navigation iconography)
  - Mammoth 1.8.0 (client-side `.docx` medical record parsing)
- **Backend & Database Platform:**
  - Supabase Cloud / Self-Hosted Supabase (PostgreSQL 15+)
  - Supabase JS Client 2.45.4
  - Extensions Enabled: `pg_trgm` (trigram fuzzy patient search), `uuid-ossp`, `pgcrypto`
  - Deno Edge Functions: `admin-create-staff`
- **Security & Authorization Model:**
  - PostgreSQL Row Level Security (RLS) enabled on all tables
  - Role-based access control: `receptionist`, `lab_technician`, `clinical_reviewer`, `superuser`
  - Strict financial immutability triggers on `public.payments`

---

## 2. Migration Package Structure

The package is organized into 7 standardized directories:

```
MK_MONGUNO_LAB_COMPLETE_MIGRATION_AUDIT_PACKAGE.zip
├── 01_DELETION_AND_IMPORT/          # Deletion transaction, 733 manifest, staging SQL, age manifest
├── 02_BACKUPS/                      # Write-blocking backups, financial snapshots, preflight verifiers
├── 03_ROLLBACK_AND_RECOVERY/        # Disaster recovery SQL, Phase 1/Phase 2 rollbacks, Option A rollbacks
├── 04_SCHEMA_AND_MIGRATIONS/        # Active migrations (20261025-20261115), proposals, Edge Functions, SQL tests
├── 05_APPLICATION_COMPATIBILITY/    # Core TS/TSX source files, RPC callers, package configs, test harnesses
├── 06_AUDIT_REPORTS_AND_EVIDENCE/   # 27 historical audit reports, runbooks, gap analyses, and current audit
└── 07_HANDOVER_DOCUMENTATION/       # Baseline spec, file inventory, and this handover report
```

---

## 3. SQL Files Inventory & Classification

A total of **32 SQL files** are included across the package:

### 3.1 Patient Replacement & Clinical Deletion (`01_DELETION_AND_IMPORT`)
1. **`execute_deletion_transaction.sql`** (56,877 bytes): Atomic clinical deletion transaction; acquires table locks, asserts 8 pre-deletion snapshot conditions, verifies detachment authorizations, deletes target clinical records via `ON DELETE SET NULL`, and confirms financial preservation.
2. **`import_733_patients.sql`** (123,111 bytes): Concurrency-hardened staged idempotent upsert of 733 historical patients with unpadded sequence allocator configuration.
3. **`pre_deletion_preview.sql`** (3,566 bytes): Non-mutating diagnostic query displaying target records vs preserved records.

### 3.2 Backup, Snapshot & Preflight SQL (`02_BACKUPS`)
4. **`capture_pre_deletion_clinical_backup.sql`** (16,663 bytes): Acquires `SHARE ROW EXCLUSIVE` locks on 6 clinical tables, captures source rows into `_backup_pre_deletion_*`, and computes SHA-256 hashes.
5. **`capture_financial_ledger_snapshot.sql`** (15,101 bytes): Runs under `REPEATABLE READ` isolation with `SHARE` locks to capture 7 payments, 4 transfers, and 5 closings into immutable `_audit_pre_deletion_*` tables.
6. **`verify_financial_ledger_integrity.sql`** (17,219 bytes): Field-by-field post-deletion verification comparing live records against snapshot tables.
7. **`verify_production_schema_and_immutability.sql`** (32,785 bytes): Read-only preflight inspecting 11 database dimensions including Section 10 (19-column daily closings) and Section 11 (PostgreSQL ACL security audit for `PUBLIC`, `postgres`, `service_role`, and `anon`/`authenticated`).

### 3.3 Recovery & Rollback SQL (`03_ROLLBACK_AND_RECOVERY`)
8. **`recover_pre_deletion_clinical_state.sql`** (48,958 bytes): Disaster recovery script restoring original clinical records from backup tables and reconnecting detached payments.
9. **`rollback_phase1_pre_import_schema.sql`** (14,892 bytes): Reverts schema extensions, drops trigram indexes, restores original allocator function.
10. **`rollback_phase2_imported_data.sql`** (19,475 bytes): Purges 733 imported patients provided zero downstream clinical dependencies have been created.
11. **`OPTION_A_FORWARD_COMPATIBLE_ROLLBACK.sql`** (23,958 bytes): Historical rollback for Option A closing schema.
12. **`OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql`** (32,400 bytes): Historical production rollback for closing reconciliation.

### 3.4 Active Supabase Migrations (`04_SCHEMA_AND_MIGRATIONS`)
13. `20261025000000_init_lab_system.sql`: Core schema (patients, visits, tests, orders, payments, closings).
14. `20261027000000_security_hardening.sql`: RLS policies, audit logs, and trigger functions.
15. `20261104000000_add_visit_nonce.sql`: Visit nonce for idempotent encounter submission.
16. `20261105000000_add_transactional_rpcs_and_security.sql`: Transactional payment and order RPCs.
17. `20261106000000_add_register_patient_rpc.sql`: Atomic patient registration RPC with sequence allocator locking.
18. `20261107000000_add_record_split_payment_rpc.sql`: Atomic split payment RPC.
19. `20261108000000_add_closing_split_fields.sql`: Cash/transfer split fields for daily closings.
20. `20261109000000_client_requirements_hardening.sql`: Payment cancellation constraints and audit logs.
21. `20261110000000_allow_multiple_daily_closings.sql`: Multiple incremental daily closings per business date.
22. `20261111000000_staff_catalogue_perms_and_result_approval.sql`: Restricts catalogue prices and adds result approval.
23. `20261112000000_correct_staff_catalogue_perms_and_lifecycle.sql`: Corrects catalogue RLS and result lifecycle.
24. `20261113000000_enforce_test_results_draft_ownership.sql`: Enforces technician draft ownership.
25. `20261114000000_patient_schema_and_allocator.sql`: Patient schema extensions, pg_trgm indexes, internal detachment authorization table, and hardened payment trigger.
26. `20261115000000_streamline_transfer_payment.sql`: Bank transfer payment recording with immediate staff confirmation.

### 3.5 Standalone & Historical Schema SQL (`04_SCHEMA_AND_MIGRATIONS`)
27. `OPTION_A_DEFINITIVE_MIGRATION.sql` (44,332 bytes)
28. `OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql` (53,577 bytes)
29. `OPTION_A_SECURITY_HARDENING.sql` (4,350 bytes)
30. `proposals/20261027000000_security_hardening_transaction_wrapped.sql` (5,160 bytes)
31. `proposals/proposed_20261025000000_init_lab_system_v2.sql` (8,420 bytes)
32. `supabase/testing/01_preflight.sql` & `02_security_tests.sql`

---

## 4. Application Files & Database Interface Layer

The application code in `05_APPLICATION_COMPATIBILITY` interacts with the database through a dedicated data access layer and global Zustand-like store:

- **`src/lib/dataAccess.ts`:** Centralized database adapter. All Supabase RPC and table queries pass through typed helpers with fallback simulation for test and offline environments.
- **`src/lib/store.ts`:** Global client state store managing reactive caching for patients, visits, orders, payments, closings, and test catalogue.
- **`src/lib/calculations.ts`:** Canonical arithmetic functions for financial rounding, split payment totals, cash discrepancies, and closing balances.
- **`src/lib/docxParser.ts`:** Client-side document parser converting Word table rows into candidate patient records.

---

## 5. Database RPC Functions & Frontend Callers Matrix

| RPC Function Name | Database Definition File | Frontend Calling File(s) | Role & Operational Purpose |
| :--- | :--- | :--- | :--- |
| **`register_patient`** / `register_patient_atomic` | `20261114000000_patient_schema_and_allocator.sql` | `src/lib/dataAccess.ts`, `PatientManagement.tsx`, `WordDocImporter.tsx` | Atomically allocates sequential patient number (`{SEQ}`) under table lock and registers patient record. |
| **`record_split_payment`** | `20261107000000_add_record_split_payment_rpc.sql` | `src/lib/dataAccess.ts`, `PaymentManager.tsx` | Atomically records two payment rows (Cash + Transfer) for a single visit, reducing visit balance in one transaction. |
| **`verify_bank_transfer`** | `20261105000000_add_transactional_rpcs_and_security.sql` | `src/lib/dataAccess.ts`, `PaymentManager.tsx` | Superuser-only RPC verifying bank transfer and recording verifier audit. |
| **`cancel_payment_atomic`** | `20261105000000_add_transactional_rpcs_and_security.sql` | `src/lib/dataAccess.ts`, `PaymentManager.tsx` | Superuser-only cancellation reverting payment amount and recalculating outstanding balance. |
| **`submit_normal_staff_daily_closing`** | `20261110000000_allow_multiple_daily_closings.sql` | `NormalStaffClosingModal.tsx` | Blind submission of physical cash count by receptionist without exposing ledger expected cash. |
| **`superuser_verify_daily_closing`** | `20261110000000_allow_multiple_daily_closings.sql` | `SuperuserClosingReconciliation.tsx` | Superuser verification of staff closing submissions with review notes. |
| **`superuser_reconcile_daily_closing`** | `20261110000000_allow_multiple_daily_closings.sql` | `SuperuserClosingReconciliation.tsx` | Superuser adjustment of cash discrepancy with mandatory non-repudiable audit logging. |
| **`submit_draft_result`** | `20261113000000_enforce_test_results_draft_ownership.sql` | `ResultsManager.tsx` | Laboratory technician draft result entry. |
| **`approve_test_result`** | `20261111000000_staff_catalogue_perms_and_result_approval.sql` | `ResultsManager.tsx` | Clinical reviewer scientific validation transition. |
| **`release_test_result`** | `20261111000000_staff_catalogue_perms_and_result_approval.sql` | `ResultsManager.tsx` | Final release transition rendering result immutable. |
| **`amend_released_result`** | `20261111000000_staff_catalogue_perms_and_result_approval.sql` | `ResultsManager.tsx` | Authorized superuser amendment recording revision history. |
| **`admin-create-staff`** | `supabase/functions/admin-create-staff/index.ts` | `StaffManager.tsx` | Supabase Edge Function creating GoTrue auth user and linked database profile. |

---

## 6. Known Dependencies Between Scripts

Execution of the patient replacement procedure requires strict adherence to this sequence:

```mermaid
flowchart TD
    A["1. verify_production_schema_and_immutability.sql<br/>(Read-only preflight: schema, triggers, RLS, Section 11 security)"] --> B["2. pre_deletion_preview.sql<br/>(Diagnostic: inspect 2 training patients vs 7 payments)"]
    B --> C["3. capture_pre_deletion_clinical_backup.sql<br/>(Acquires SHARE ROW EXCLUSIVE locks -> _backup_pre_deletion_*)"]
    C --> D["4. capture_financial_ledger_snapshot.sql<br/>(REPEATABLE READ + SHARE locks -> _audit_pre_deletion_*)"]
    D --> E["5. Migration 20261114000000<br/>(Deploys columns, pg_trgm, internal.payment_detachment_authorizations, updated trigger)"]
    E --> F["6. execute_deletion_transaction.sql<br/>(Sets session flag, populates detachment auth, deletes training patients, detaches payments)"]
    F --> G["7. import_733_patients.sql<br/>(Stages manifest, detects collisions, upserts 733 patients, sets allocator)"]
    G --> H["8. verify_financial_ledger_integrity.sql<br/>(Exhaustive comparison: live vs snapshot tables)"]

    subgraph Rollback_Paths["Emergency Rollback Paths"]
        F -. "Failure in Deletion" .-> R1["recover_pre_deletion_clinical_state.sql"]
        G -. "Failure in Import" .-> R2["rollback_phase2_imported_data.sql"]
        E -. "Schema Reversion" .-> R3["rollback_phase1_pre_import_schema.sql"]
    end
```

---

## 7. Existing Audit Findings and Unresolved Discrepancies

The independent audit must pay specific attention to the following four technical findings:

### 7.1 Baseline Record Count Discrepancy (CRITICAL)
- **Verified Baseline in Brief:** 2 patients, **6 visits**, **8 ordered tests**, **4 test results**, **1 result revision**, 1 lab settings record.
- **Current Deletion Script Assertions:** `scripts/execute_deletion_transaction.sql` and `scripts/capture_pre_deletion_clinical_backup.sql` currently assert:
  - Patients: 2
  - Visits: **5**
  - Ordered tests: **7**
  - Test results: **3**
  - Result revisions: **0**
- **Handover Evaluation:**
  If executed in production as currently coded, `execute_deletion_transaction.sql` will throw a precondition exception (`Expected 5 target visits, found 6`) and abort. The script was developed against an earlier snapshot prior to the creation of the 6th visit and 8th ordered test. The script's precondition assertions, backup queries, and deletion targets must be reviewed and aligned with the verified 6-visit/8-test baseline before any future deployment.

### 7.2 Patient Sequence Allocator Alignment
- **Verified Baseline in Brief:** Patient number format is `{SEQ}`, prefix is `''`, and existing `next_patient_seq` in production is **`1003`**.
- **Current Allocator Logic:** `scripts/import_733_patients.sql` and `20261114000000_patient_schema_and_allocator.sql` currently contain `GREATEST(..., 963)`.
- **Handover Evaluation:** The calculation must safely preserve the existing `1003` allocator (`GREATEST(existing_seq, 963)` will evaluate to `1003`), ensuring the sequence never resets backward to 963. The independent auditor should verify that `next_patient_seq` is preserved at `1003`.

### 7.3 Payment Trigger Immutability & Detachment Mechanism
- **Active Trigger:** `public.trg_payments_protect_immutability` executing `public.fn_protect_payment_immutability()`.
- **Finding:** The trigger explicitly rejects updates that change `payments.patient_id` or `payments.visit_id`. Foreign key cascading `ON DELETE SET NULL` will be rejected by this trigger unless authorized.
- **Remediation in Package:** Migration `20261114000000` and `execute_deletion_transaction.sql` implement exact-value authorization via `internal.payment_detachment_authorizations`, requiring `app.allow_payment_patient_detachment = 'on'` and privileged caller verification.
- **Handover Evaluation:** The auditor must evaluate whether this exact-value authorization model meets institutional security and audit standards.

### 7.4 Daily Closing Option A Schema & Historical Discrepancy Invariants
- **19-Column Schema:** `id`, `staff_id`, `staff_name`, `business_date`, `physical_cash_submitted`, `transfer_amount_submitted`, `expected_cash`, `expected_transfer`, `total_sales`, `total_received`, `difference`, `cash_discrepancy`, `reconciliation_version`, `status`, `reviewed_by`, `reviewer_name`, `reviewed_at`, `review_notes`, `submitted_at`.
- **Preservation Invariants:**
  - Closing `15413c27-d75c-444a-a2f8-3fde34224ed1` must retain cash discrepancy of **-₦8,500.00**.
  - Closing `cca82ba7-f308-410a-b333-e71e72d2509d` must retain cash discrepancy of **+₦10,000.00**.
  - Payment `REC-202611-9119` must maintain its foreign key reference to daily closing `15413c27-d75c-444a-a2f8-3fde34224ed1`.

---

## 8. Missing Files or Evidence

1. **Full Offline Database Dump:** No `.dump` or `.sql` export of the entire production database is stored in the workspace. Preflight inspection scripts (`verify_production_schema_and_immutability.sql`) provide live catalog inspection.
2. **Environment Secrets:** `.env` and `.env.production` files containing Supabase service-role keys and database passwords are intentionally excluded from this package.
3. **Draft Migration Versions:** Obsolete intermediate filenames `20261111000000_staff_catalogue_perms_and_results_access.sql` and `20261113000000_enforce_test_results_draft_owner_update.sql` do not exist; their canonical active counterparts are included.

---

## 9. Conflicting Versions of Scripts

- **`scripts/` vs `OPTION_A_*.sql`:**
  - Files prefixed with `OPTION_A_` in the repository root represent the previous migration phase that introduced multiple daily closings and blind cash submissions.
  - Files in `scripts/` represent the active patient replacement package.
- **Archived ZIP Packages in Root:**
  - Multiple historical iteration archives exist in the root folder (`MK_Monguno_Revised_Patient_Replacement_Package.zip`, `MK_Monguno_Hardened_Patient_Replacement_Package.zip`, `MK_Monguno_Final_Hardened_Patient_Replacement_Package.zip`, `MK_Monguno_Preflight_Verified_Patient_Replacement_Package.zip`, `MK_Monguno_Production_Preflight_Security_Audited_Package.zip`).
  - The newly created `MK_MONGUNO_LAB_COMPLETE_MIGRATION_AUDIT_PACKAGE.zip` supersedes all previous archives for independent audit purposes.

---

## 10. Uncertainties Requiring Independent Review

1. **Clinical Parentage of the 6th Visit & 8th Test Order:**
   Does the 6th visit belong to training patient 1, training patient 2, or a walk-in patient? The auditor must inspect the actual `patient_id` of the 6th visit in production to ensure that target deletion filters capture it correctly.
2. **Result Revision Parentage:**
   The single `public.result_revisions` record must be verified to confirm whether it is linked to one of the training test results slated for deletion.
3. **Intended Execution Role in Production:**
   In the production environment, determine whether the deletion transaction will be executed via direct `psql` connection as role `postgres` or via Supabase SQL Editor / API client as role `service_role`. Both roles are verified in Section 11 of the preflight script.

