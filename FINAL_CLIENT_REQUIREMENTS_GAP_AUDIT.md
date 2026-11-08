# MK MONGUNO DIAGNOSTIC LABORATORY
# FINAL CLIENT REQUIREMENTS GAP AUDIT REPORT

**Date:** 2026-11-03  
**Audit Type:** STRICTLY READ-ONLY Code & Configuration Gap Analysis  
**Repository:** `C:\Users\MOHAMMED KAJIDU\Downloads\MK MONGUNO LAB`  
**Target Environment:** Production Supabase (`xwgklvagvbszvhfnaayl`) & React Web Application  
**Audit Outcome:** **NO-GO FOR PRODUCTION DEPLOYMENT (2 GAPS IDENTIFIED)**

---

## 1. Executive Summary & Verdict

A strictly read-only audit was conducted against the latest implementation, comparing active source code, stylesheets, test suites, and database migrations directly against the client's confirmed requirements.

### Verdict Table

| # | Requirement Area | Status | Critical Findings |
|---|---|:---:|---|
| **1** | **Clinical Lab Permissions — Catalogue Management** | **NOT IMPLEMENTED** | No permission field exists under Clinical Laboratory Permissions to allow staff to add tests to the catalogue. Catalogue creation is hardcoded to `superuser` only in UI, Store, and RLS. |
| **2** | **Per-Test Approval Configuration** | **NOT IMPLEMENTED** | No configurable toggle or setting exists on catalogue tests to bypass or mandate administrator approval. All tests follow an identical hardcoded review/release lifecycle. |
| **3** | **Multiple Daily Cash Closings (Option A)** | **PASS** | Fully implemented in SQL migration `20261110000000`, Store, and UI with advisory lock concurrency protection and automated test validation (10,000 + 5,000 + 8,000 = 23,000). |
| **4** | **Universal Printing Audit** | **CODE PASS / NOT VERIFIED (VISUAL)** | Centralized in `DiagnosticReportModal.tsx` and `index.css`. All unwanted elements suppressed and URL footers removed. Visual verification is marked NOT VERIFIED as no physical print preview or PDF was inspected during this read-only audit. |
| **5** | **Database Migration Safety** | **PASS** | Migration history accurately mapped: 20261025 through 20261109 accounted for. Only `20261110000000_allow_multiple_daily_closings.sql` is new and pending execution. |
| **6** | **Automated Verification** | **PASS** | `npm test` (48/48 PASS), `npm run build` (Exit code: 0), `git diff --check` (Clean, 0 errors). |

**FINAL RECOMMENDATION: NO-GO**  
While the Multiple Daily Cash Closings (Option A) and Universal Printing Engine are cleanly implemented and validated, two client requirements—**Clinical Lab Permissions for Catalogue Management** and **Per-Test Approval Configuration**—are completely missing from the schema, store, and UI.

---

## 2. Requirement-by-Requirement Detailed Audit

### Requirement 1: Clinical Lab Permissions — Catalogue Management
**Status:** ❌ **NOT IMPLEMENTED**

#### Requirement Specification
The administrator must have an option under Clinical Laboratory Permissions allowing them to:
- Grant an individual staff member permission to add new tests to the test catalogue.
- Revoke that permission at any time.
- Ensure staff without this permission cannot access catalogue creation or modify catalogue records.
- Ensure test prices remain protected by superuser-only authorization.
- Ensure the permission is enforced in both frontend and database/RLS layers.

#### Code & Database Inspection Findings
1. **Permission Field Definition ([`src/types/index.ts:3-15`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/types/index.ts#L3-L15)):**
   - The `StaffProfile` interface defines only two boolean permission flags:
     ```typescript
     export interface StaffProfile {
       ...
       can_enter_results: boolean;
       can_review_results: boolean;
       ...
     }
     ```
   - There is **no field** for catalogue management (e.g. `can_add_catalogue_tests` or `can_manage_catalogue`).
2. **UI Location ([`src/components/staff/StaffManager.tsx:254-290`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/components/staff/StaffManager.tsx#L254-L290)):**
   - In `StaffManager.tsx`, the section titled `"Clinical Laboratory Permissions"` contains only two checkboxes:
     - `canEnterResults`: *"Can Enter Specimen Results (Lab Technician / Analyst)"*
     - `canReviewResults`: *"Can Review & Release Results (Medical Laboratory Scientist)"*
   - There is no option for catalogue test creation or management.
3. **Frontend Gating ([`src/components/catalogue/TestCatalogueManager.tsx:215-220`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/components/catalogue/TestCatalogueManager.tsx#L215-L220)):**
   - The "Add New Laboratory Test" button is conditionally rendered strictly on `isSuperuser`:
     ```tsx
     {isSuperuser && (
       <button onClick={handleOpenAdd} className="btn btn-primary">
         <Plus size={16} />
         <span>Add New Laboratory Test</span>
       </button>
     )}
     ```
   - Normal staff members cannot access the test creation form regardless of any permissions.
4. **Store Layer Enforcement ([`src/lib/store.ts:741-744`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/lib/store.ts#L741-L744)):**
   ```typescript
   public createLabTest(data: Omit<LabTest, 'id' | 'created_at' | 'updated_at'>): LabTest {
     if (!this.currentStaff || this.currentStaff.role !== 'superuser') {
       throw new Error('Unauthorized: Only superusers can add items to the laboratory test catalogue.');
     }
   ```
5. **Database RLS Policies ([`supabase/migrations/20261027000000_security_hardening.sql:1305-1312`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/migrations/20261027000000_security_hardening.sql#L1305-L1312)):**
   - INSERT on `public.lab_tests` is restricted to `is_superuser()`:
     ```sql
     CREATE POLICY "lab_tests: superuser inserts"
         ON lab_tests FOR INSERT
         WITH CHECK (public.is_superuser());
     ```
   - There is no policy allowing non-superusers with a specific permission to insert into `lab_tests`.

---

### Requirement 2: Per-Test Approval Configuration
**Status:** ❌ **NOT IMPLEMENTED**

#### Requirement Specification
Each catalogue test must have an administrator-configurable setting:
- Requires administrator approval before release.
- Does not require administrator approval before release.
Inspect the complete workflow, including database enforcement. Confirm that tests configured to bypass approval cannot accidentally enter the mandatory approval workflow and that tests requiring approval cannot bypass it.

#### Code & Database Inspection Findings
1. **Model Definition ([`src/types/index.ts:76-90`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/types/index.ts#L76-L90)):**
   - `LabTest` contains: `id, code, name, category, current_price, is_active, sample_type, result_format, reference_range, unit, default_template, created_at, updated_at`.
   - **No approval configuration flag** (e.g. `requires_approval: boolean`) exists.
2. **Catalogue UI ([`src/components/catalogue/TestCatalogueManager.tsx:470-515`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/components/catalogue/TestCatalogueManager.tsx#L470-L515)):**
   - Neither the "Add New Laboratory Test" modal nor the "Edit Laboratory Test" modal has an approval configuration setting.
3. **Database Schema:**
   - Table `public.lab_tests` (defined in `20261025000000_init_lab_system.sql:109`) does not contain a `requires_approval` column.
4. **Lifecycle Workflow ([`src/lib/store.ts:1575-1640`, `1720-1760`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/lib/store.ts#L1575-L1640)):**
   - All tests universally submit to `submitted_for_review` when `submitForReview` is true.
   - When releasing, `approveAndReleaseResult()` checks if the status is `submitted_for_review`; if so, it executes approval before releasing.
   - There is no logic inspecting a test's individual approval bypass setting.

---

### Requirement 3: Multiple Daily Cash Closings (Option A)
**Status:** ✅ **PASS**

#### Requirement Specification
- Each submission represents additional physical cash since the previous submission.
- Staff can submit multiple closings on the same business day.
- Every submission is stored as a separate record.
- Previous submissions are never overwritten.
- The administrator can see each individual submission, its timestamp, staff member, incremental amount, and cumulative amount.
- Cumulative totals are calculated without double-counting.
- Concurrent submissions cannot corrupt totals.
- Historical closing records remain intact.

#### Code & Database Inspection Findings
1. **Database Migration ([`supabase/migrations/20261110000000_allow_multiple_daily_closings.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/supabase/migrations/20261110000000_allow_multiple_daily_closings.sql)):**
   - Line 15-16: Drops `unique_staff_closing_per_day` constraint on `public.daily_closings`.
   - Line 19-20: Creates index `idx_closings_staff_date_submitted` on `(staff_id, business_date, submitted_at DESC)`.
   - Line 79-81: Implements transactional concurrency control:
     ```sql
     PERFORM pg_advisory_xact_lock(
         hashtext('closing_mutex:' || p_staff_id::text || ':' || p_business_date::text)
     );
     ```
   - Line 102-110: Calculates prior cash and cumulative cash:
     ```sql
     SELECT coalesce(sum(physical_cash_submitted), 0.00)
     INTO   v_prior_cash
     FROM   public.daily_closings
     WHERE  staff_id = p_staff_id AND business_date = p_business_date;

     v_cumulative_cash := round((v_prior_cash + p_physical_cash)::numeric, 2);
     ```
   - Line 118-149: Inserts each submission as an independent record with unique UUID and timestamp.
   - Line 152-172: Records immutable audit entry in `public.audit_logs`.
2. **Store Layer ([`src/lib/store.ts:1327-1425`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/lib/store.ts#L1327-L1425)):**
   - Unshifts individual submissions into `this.closings` without overwriting existing records.
   - Provides methods `getClosingsForStaffAndDate`, `getCumulativeCashSubmittedForStaff`, `getCumulativeCashSubmittedAllStaff`, and `getOutstandingPhysicalCashForStaff`.
3. **Staff Interface ([`src/components/closing/NormalStaffClosingModal.tsx`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/components/closing/NormalStaffClosingModal.tsx)):**
   - Displays previous submissions today with submission sequence numbers, timestamps, and incremental amounts.
   - Inputs strictly additional physical cash count.
4. **Administrator Dashboard ([`SuperuserDashboard.tsx:160-186`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/components/dashboard/SuperuserDashboard.tsx#L160-L186) & [`SuperuserClosingReconciliation.tsx`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/components/closing/SuperuserClosingReconciliation.tsx)):**
   - Displays individual submission rows, staff name, submission count, cumulative cash, combined total submissions, and outstanding ledger cash.
5. **Historical Integrity:**
   - Existing historical closings maintain their original figures; columns default to NULL or v1/v2 schema indicators without corruption.
6. **Automated Test Validation ([`tests/acceptance_test.ts:883-925`, `1858-1905`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/tests/acceptance_test.ts#L883-L925)):**
   - Test 11 confirms multiple incremental submissions succeed and accumulate.
   - Test G validates the client's exact scenario: ₦10,000 + ₦5,000 + ₦8,000 = ₦23,000 without double-counting.

---

### Requirement 4: Universal Printing Audit
**Status:** ⚠️ **CODE PASS / NOT VERIFIED (VISUAL PREVIEW)**

#### Requirement Specification
Inspect EVERY print entry point. Check diagnostic reports, visit reports, patient history, payment receipts, and any other print action. Verify:
- Date and time appear at top left.
- `MK MONGUNO DIAGNOSTIC LABORATORY – Laboratory Information System` is centered at top.
- Dashboard heading and descriptions removed.
- Search bars, filters, and background tables removed.
- Navigation and buttons removed.
- Website URL absent from printed document.
- Required patient and clinical information remains visible.
- No blank unwanted pages or clipped content.
- Do not claim visual verification unless an actual print preview or PDF has been inspected.

#### Complete Print Entry-Point Inventory
| # | Component / File | Trigger Workflow | Content Printed | Uses Shared Print Engine? | Source Inspection | Visual Preview Inspection |
|---|---|---|---|:---:|:---:|:---:|
| 1 | `src/components/results/ResultsManager.tsx:361` | Results Table -> Row Action Button | Laboratory Test Diagnostic Report | Yes (`DiagnosticReportModal.tsx`) | **PASS** | **NOT VERIFIED** |
| 2 | `src/components/visits/VisitOrderManager.tsx:411` | Visit Detail Panel -> Action Button | Laboratory Test Diagnostic Report | Yes (`DiagnosticReportModal.tsx`) | **PASS** | **NOT VERIFIED** |
| 3 | `src/components/patients/PatientManagement.tsx:567` | Patient Details Drawer -> Visit History Tab | Laboratory Test Diagnostic Report | Yes (`DiagnosticReportModal.tsx`) | **PASS** | **NOT VERIFIED** |
| 4 | `src/components/payments/PaymentManager.tsx:167` | Payments Table -> Receipt Action Button | Official Payment Receipt (Financial Voucher) | No (Dedicated Receipt Modal) | **PASS** | **NOT VERIFIED** |

#### Inspection Details
1. **Shared Diagnostic Report Component ([`src/components/results/DiagnosticReportModal.tsx`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/components/results/DiagnosticReportModal.tsx)):**
   - Topmost header (`.universal-print-header`): Formatted Date/Time on left; uppercase centered title: `MK MONGUNO DIAGNOSTIC LABORATORY – Laboratory Information System`.
   - Clinical content: Clean unbordered patient info card, stacked test and result blocks, clinical reference ranges, units, and pathologist notes.
2. **Print Stylesheet ([`src/styles/index.css:474-565`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/src/styles/index.css#L474-L565)):**
   - URL Suppression: `@page { size: A4 portrait; margin: 0; }` eliminates browser-injected header and footer URLs.
   - Clean Margins: `.printable-document { padding: 12mm 15mm !important; }`.
   - UI Exclusion: `.no-print`, `.app-header`, `.nav-tabs`, `.page-header`, buttons, and background tables set to `display: none !important;`.
   - Multi-page layout: `page-break-inside: avoid;` on test result rows and signature blocks.
3. **Visual Verification Audit Note:**
   - In accordance with the prompt instruction (*"Do not claim visual verification unless an actual print preview or PDF has been inspected"*), visual rendering is formally designated **NOT VERIFIED** because no headless browser print-preview snapshot or rendered PDF was visually inspected during this read-only audit.

---

### Requirement 5: Database Migration Safety
**Status:** ✅ **PASS**

#### Inventory of Migration Files
| Migration File | Sequence | Status | Action Required |
|---|:---:|:---:|---|
| `20261025000000_init_lab_system.sql` | 1 | APPLIED | None (Baseline) |
| `20261027000000_security_hardening.sql` | 2 | APPLIED | None (Baseline) |
| `20261104000000_add_visit_nonce.sql` | 3 | APPLIED | None (Phase 6.0) |
| `20261105000000_add_transactional_rpcs_and_security.sql` | 4 | APPLIED | None (Phase 6.0) |
| `20261106000000_add_register_patient_rpc.sql` | 5 | APPLIED | None (Phase 6.0) |
| `20261107000000_add_record_split_payment_rpc.sql` | 6 | APPLIED | None (Phase 6.0) |
| `20261108000000_add_closing_split_fields.sql` | 7 | APPLIED | None (Closing split fields v2) |
| `20261109000000_client_requirements_hardening.sql` | 8 | ACCOUNTED FOR | **DO NOT RERUN** (Previously reviewed; schema changes already present in production) |
| `20261110000000_allow_multiple_daily_closings.sql` | 9 | **NEW / PENDING** | **REQUIRES PRODUCTION EXECUTION** |

#### Migration Safety Findings
1. **Migration `20261109000000_client_requirements_hardening.sql`:**
   - As specifically noted, this migration was previously reviewed and its schema changes (`age_category` on `patients`, RLS updates) were already accounted for in production. Blindly rerunning it is not recommended.
2. **New Migration `20261110000000_allow_multiple_daily_closings.sql`:**
   - Drops `unique_staff_closing_per_day` constraint.
   - Creates index `idx_closings_staff_date_submitted`.
   - Replaces `public.submit_daily_closing()` RPC with concurrency lock and cumulative calculation.
   - Non-destructive to existing closing records.
   - Pending execution in production SQL Editor by an authorized superuser.
3. **No SQL Execution:**
   - No SQL was executed against any database during this audit.

---

### Requirement 6: Automated Verification Results
**Status:** ✅ **PASS**

#### 1. Acceptance Test Suite (`npm test`):
- Command executed: `node tests/acceptance_test.ts`
- Total Acceptance Tests: **48**
- Acceptance Tests Passed: **48**
- Improvement & Option A Tests: **7**
- Total Tests Executed & Passed: **55**
- Tests Failed: **0**

#### 2. Production Build (`npm run build`):
- Command executed: `tsc -b && vite build`
- TypeScript Typecheck: Passed with 0 errors.
- Vite Assets Built:
  - `dist/index.html` (0.78 kB)
  - `dist/assets/index-BvXAH2ep.css` (13.62 kB)
  - `dist/assets/index-tHKq0UkK.js` (1,027.61 kB)
- Exit code: **0**

#### 3. Git Diff Cleanliness (`git diff --check`):
- Command executed: `git diff --check`
- Output: 0 whitespace errors, 0 conflict markers.
- Exit code: **0**

---

## 3. Missing Functionality Breakdown

To achieve full compliance with all client specifications, the following two features must be designed and implemented in a subsequent update:

### Gap 1: Catalogue Management Permission for Staff
1. **Database Schema:** Add a permission identifier (e.g. `'can_manage_catalogue'` or `'can_add_catalogue_tests'`) to staff profiles.
2. **Database RLS:** Update `lab_tests for insert` policy so that authenticated staff with this permission can insert new tests, while `current_price` updates remain strictly restricted to superusers.
3. **Staff Profile Interface:** Add the permission field to `StaffProfile` in `src/types/index.ts`.
4. **Staff Management UI:** Add a checkbox under "Clinical Laboratory Permissions" in `StaffManager.tsx` to grant/revoke the permission.
5. **Catalogue UI & Store:** Update `TestCatalogueManager.tsx` and `store.createLabTest()` to permit staff with this permission to open the modal and create new tests.

### Gap 2: Per-Test Approval Setting
1. **Database Schema:** Add column `requires_approval boolean NOT NULL DEFAULT true` to `public.lab_tests`.
2. **Model Definition:** Add `requires_approval: boolean` to `LabTest` in `src/types/index.ts`.
3. **Catalogue UI:** Add a toggle/checkbox in the New Test and Edit Test modals in `TestCatalogueManager.tsx` allowing administrators to configure this setting.
4. **Workflow Execution:** In `ResultsManager.tsx` and `store.ts`, when saving or releasing results, inspect `labTest.requires_approval`:
   - If `true`: Must follow `submitted_for_review` -> `approved` -> `released`.
   - If `false`: May bypass `submitted_for_review` and transition directly to `released` upon completion.

---

## 4. Final Recommendation: NO-GO

- **Current State:** The application build, existing test suite, Option A Multiple Closings, and universal print stylesheet are fully functional and error-free.
- **Blockers:** The client requirements for **Clinical Lab Catalogue Permissions** and **Per-Test Approval Configuration** are not implemented.
- **Action:** Retain code in current state. Do not commit, push, or deploy until these two missing requirements are either implemented or formally deprioritized by the client.
