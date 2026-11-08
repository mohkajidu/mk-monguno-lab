# OPTION A — PRODUCTION SCHEMA CORRECTION REPORT (REVISED)

**Project:** MK Monguno Medical Laboratory Management System  
**Target Environment:** Hosted Production Supabase (Project ID: `xwgklvagvbszvhfnaayl`, AWS `eu-west-1`, PostgreSQL 17.11)  
**Execution Boundary:** STRICTLY READ-ONLY AUDIT & LOCAL FILE EDITING ONLY  
**Deliverables Prepared:**
1. [`OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql) (51,191 bytes, 1,123 lines)
2. [`OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql) (29,936 bytes, 638 lines)
3. [`OPTION_A_PRODUCTION_CORRECTION_REPORT.md`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_CORRECTION_REPORT.md)  
**Audit Date:** 2026-11-05T17:05:00+01:00  
**Current Audit Status:** **STATIC AUDIT VERIFIED — RUNTIME VALIDATION OUTSTANDING**

---

## 1. Executive Summary & Change Log

Following the read-only production preflight audit conducted against Supabase project `xwgklvagvbszvhfnaayl` (documented in [`OPTION_A_PRODUCTION_PREFLIGHT_REPORT.md`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_PREFLIGHT_REPORT.md)), the production migration and forward-compatible rollback scripts were hardened. An additional targeted defect review identified five specific edge-case and accounting requirements, which have now been fully resolved in the standalone SQL deliverables.

### Master Targeted Change Log

| Item # | Defect / Requirement | Section in Migration / Rollback | Applied Targeted Correction |
| :---: | :--- | :--- | :--- |
| **1** | **UUID correction tracking** | Migration: Sec 2.2, 9<br/>Rollback: Sec 4.5 | Changed `closing_corrections.cascaded_to` from `INTEGER[]` to `UUID[]` (matching `daily_closings.id`). Updated `apply_closing_correction()` to collect all subsequent adjusted closing IDs into `v_cascaded_ids UUID[]` and persist them in `closing_corrections.cascaded_to` and `audit_logs`. |
| **2** | **Approved subsequent closings** | Migration: Sec 9<br/>(Cascade Authorization) | Replaced single-row token insertion with batch registration in `internal.closing_correction_authorizations` for `p_closing_id` AND every row in `v_cascaded_ids`. Allows cascaded recalculation across already-approved subsequent closings without triggering immutability exceptions, while keeping immutability strictly enforced for all non-affected closings. |
| **3** | **Payment idempotency & retries** | Migration: Sec 5, 7 | 1. Upgraded fallback nonce in `record_lab_payment()` to hash `visit_id`, `payment_method`, `receipt_number`, `amount`, and `business_date`.<br/>2. Added `pg_advisory_xact_lock(hashtext('payment_nonce:' || p_nonce))` to serialize concurrent retries before checking cache.<br/>3. Rejection of reused nonces with altered arguments (`23505`) guaranteed before row updates. |
| **4** | **Transfer accounting** | Migration: Sec 6<br/>Rollback: Sec 4.2 | In `submit_daily_closing()`, set `transfer_amount_submitted` in the inserted `daily_closings` row to `v_expected_transfer` (authoritatively derived from active `payments` records). Completely removed reliance on `p_actual_transfer` for reconciliation while preserving the parameter for frontend RPC caller compatibility. |
| **5** | **Rollback security & grants** | Rollback: Sec 7.1 - 7.4 | Documented exact preflight baseline permissions (`record_lab_payment`, `cancel_lab_payment`, and `apply_closing_correction` had legacy `anon` grants). Rollback defaults to safe posture (`authenticated` & `service_role` only). Commented-out statements provided if literal insecure restoration is demanded. Validated that all 12 RLS policies match preflight catalog verbatim. |

---

## 2. Granular Resolution of Targeted Corrections

### 2.1 Correction 1: UUID Correction Tracking

#### Root Cause
In earlier drafts, `closing_corrections.cascaded_to` was declared as `INTEGER[]`, whereas `public.daily_closings.id` is of type `UUID`. Furthermore, `apply_closing_correction()` did not collect subsequent closing IDs, leaving `cascaded_to` permanently empty.

#### Correction Applied
1. **DDL Definition (Migration Section 2.2):**
   ```sql
   DO $$
   BEGIN
     IF NOT EXISTS (
       SELECT 1 FROM information_schema.columns 
       WHERE table_schema = 'public' AND table_name = 'closing_corrections' AND column_name = 'cascaded_to'
     ) THEN
       ALTER TABLE public.closing_corrections ADD COLUMN cascaded_to UUID[] DEFAULT ARRAY[]::UUID[];
     ELSE
       IF EXISTS (
         SELECT 1 FROM information_schema.columns 
         WHERE table_schema = 'public' AND table_name = 'closing_corrections' 
           AND column_name = 'cascaded_to' AND udt_name = '_int4'
       ) THEN
         ALTER TABLE public.closing_corrections ALTER COLUMN cascaded_to TYPE UUID[] USING cascaded_to::text[]::uuid[];
       END IF;
     END IF;
   END $$;
   ```
2. **Deterministic Subsequent Closing Collection (Migration Section 9):**
   ```sql
   SELECT COALESCE(array_agg(id ORDER BY submitted_at ASC), ARRAY[]::UUID[])
   INTO v_cascaded_ids
   FROM (
     SELECT id
     FROM public.daily_closings
     WHERE staff_id = v_meta_staff_id
       AND business_date = v_meta_business_date
       AND submitted_at > v_target_closing.submitted_at
     ORDER BY submitted_at ASC
     FOR UPDATE
   ) sub;
   ```
3. **Persistence:**
   `v_cascaded_ids` is written directly into `public.closing_corrections(cascaded_to)` and recorded in `audit_logs.new_values`.

---

### 2.2 Correction 2: Approved Subsequent Closings & Cascade Authorization

#### Root Cause
Under Option A, daily closings are immutable once in `'approved'` status. The immutability trigger `fn_protect_closing_immutability()` enforces this by verifying that any update to an approved closing has an active transaction authorization token in `internal.closing_correction_authorizations`:
```sql
IF OLD.status = 'approved' THEN
  IF NOT EXISTS (
    SELECT 1 FROM internal.closing_correction_authorizations
    WHERE xact_id = pg_current_xact_id()::text AND closing_id = OLD.id
  ) THEN
    RAISE EXCEPTION 'Immutability violation: Daily closing % is approved...';
  END IF;
END IF;
```
Previously, `apply_closing_correction()` registered an authorization token **only for the target closing** (`p_closing_id`). When it subsequently executed `UPDATE public.daily_closings ... WHERE submitted_at > v_target_closing.submitted_at`, any later closing that had already been approved by a manager immediately caused PostgreSQL to raise an immutability exception, aborting the superuser's correction.

#### Correction Applied
In `apply_closing_correction()` (Section 9), transaction authorization tokens are explicitly registered for both the target closing row AND every affected subsequent closing row:
```sql
-- Step 8: Transaction Authorization Token Registration
-- Authorize target closing
INSERT INTO internal.closing_correction_authorizations (closing_id, authorized_by, xact_id)
VALUES (p_closing_id, v_authorizer_id, pg_current_xact_id()::text)
ON CONFLICT (closing_id, xact_id) DO NOTHING;

-- Authorize all cascaded subsequent closings (even if already approved)
IF array_length(v_cascaded_ids, 1) > 0 THEN
  INSERT INTO internal.closing_correction_authorizations (closing_id, authorized_by, xact_id)
  SELECT unnest_id, v_authorizer_id, pg_current_xact_id()::text
  FROM unnest(v_cascaded_ids) AS unnest_id
  ON CONFLICT (closing_id, xact_id) DO NOTHING;
END IF;
```

#### Security Properties Preserved
1. **No Broad Bypass:** No global flags, bypass session variables, or trigger disables are used.
2. **Row-Specific Scope:** Only the exact closing rows being modified in this transaction are authorized.
3. **Transaction Bound:** Tokens are indexed by `pg_current_xact_id()::text`. As soon as the transaction commits or aborts, the tokens become invalid.
4. **Caller Verified:** Only an authenticated superuser (`public.is_superuser() = true`) can register tokens.

---

### 2.3 Correction 3: Payment Idempotency & Concurrency Hardening

#### Root Cause
1. In `record_lab_payment()`, the deterministic fallback nonce only hashed `visit_id`, `receipt_number`, and `amount`. It omitted `payment_method` and `business_date`.
2. In `record_split_payment()`, the cache lookup was performed prior to acquiring the advisory shift lock. Concurrent retry requests with the same nonce could simultaneously pass the cache lookup, and then sequentially insert duplicate payments and corrupt patient visit balances before failing on duplicate key in `internal.payment_requests`.

#### Correction Applied
1. **Multi-Parameter Fallback Nonce (Section 7):**
   ```sql
   v_effective_nonce := COALESCE(
     NULLIF(trim(p_nonce), ''),
     'LEGACY-PAY-' || md5(
       p_visit_id::text || ':' || 
       lower(trim(COALESCE(p_payment_method, ''))) || ':' || 
       trim(COALESCE(p_receipt_number, '')) || ':' || 
       round(p_amount::numeric, 2)::text || ':' || 
       COALESCE(p_business_date::text, '')
     )
   );
   ```
2. **Nonce Advisory Serialization Lock (Section 5):**
   Before inspecting the cache or locking the shift, `record_split_payment()` acquires an exclusive transaction advisory lock on the nonce:
   ```sql
   IF p_nonce IS NOT NULL AND trim(p_nonce) <> '' THEN
     PERFORM pg_advisory_xact_lock(hashtext('payment_nonce:' || trim(p_nonce)));
     ...
   ```
3. **Comprehensive Request Hash Validation:**
   The request hash validates all input parameters:
   ```sql
   v_request_hash := md5(
     p_visit_id::text || '|' || 
     round(p_cash_amount::numeric, 2)::text || '|' || 
     round(p_transfer_amount::numeric, 2)::text || '|' || 
     COALESCE(trim(p_cash_receipt_number), '') || '|' || 
     COALESCE(trim(p_transfer_receipt_number), '') || '|' || 
     p_business_date::text || '|' || 
     COALESCE(trim(p_notes), '') || '|' ||
     v_target_staff_id::text
   );
   ```
   If a cached nonce is submitted with different parameters, PostgreSQL raises:
   `ERROR 23505: Idempotency conflict: Nonce "..." was previously used with different payment arguments`.
4. **Concurrency Safety:**
   Concurrent retries block at `payment_nonce`. The first transaction commits the payment and writes the cache. The second transaction unblocks, detects the cached response, and returns it immediately without modifying payment rows or visit balances.

---

### 2.4 Correction 4: Transfer Accounting Derived from Payment Records

#### Root Cause
Under Option A Gross Cashier Ledger Accounting, cashiers only count and submit **physical cash**. Transfer payments are electronic transactions already logged authoritatively in `public.payments`. Previously, `submit_daily_closing()` inserted the caller-supplied parameter `p_actual_transfer` into `daily_closings.transfer_amount_submitted`, creating a discrepancy whenever the frontend passed `0`.

#### Correction Applied
In `submit_daily_closing()` (Section 6):
1. **Reconciliation Math:**
   ```sql
   v_cumulative_cash  := round((v_prev_cumulative_cash + p_physical_cash)::numeric, 2);
   v_total_sales      := round((v_expected_cash + v_expected_transfer)::numeric, 2);
   v_total_received   := round((v_cumulative_cash + v_expected_transfer)::numeric, 2);
   v_difference       := round((v_total_received - v_total_sales)::numeric, 2);
   v_cash_discrepancy := round((v_cumulative_cash - v_expected_cash)::numeric, 2);
   ```
2. **Closing Table INSERT:**
   `transfer_amount_submitted` is authoritatively set to `v_expected_transfer` (derived from active payment rows):
   ```sql
   INSERT INTO public.daily_closings (
     staff_id, staff_name, business_date, physical_cash_submitted,
     transfer_amount_submitted, expected_cash, expected_transfer,
     total_sales, total_received, difference, cash_discrepancy,
     reconciliation_version, status, review_notes, submitted_at
   ) VALUES (
     v_target_staff_id, v_staff_name, p_business_date,
     round(p_physical_cash::numeric, 2),
     v_expected_transfer, -- <= DERIVED FROM AUTHORITATIVE PAYMENTS
     v_expected_cash, v_expected_transfer, v_total_sales,
     v_total_received, v_difference, v_cash_discrepancy,
     2, 'submitted', p_notes, now()
   ) RETURNING id INTO v_closing_id;
   ```
3. **Frontend RPC Compatibility:**
   `p_actual_transfer NUMERIC DEFAULT 0` is retained in the function signature. Existing frontend callers passing `p_actual_transfer` continue to execute without PostgREST parameter mismatch errors.

---

### 2.5 Correction 5: Rollback Security & Forensic Grant Comparison

#### Preflight Forensic Baseline
The read-only preflight query on `pg_proc` (documented in `OPTION_A_PRODUCTION_PREFLIGHT_REPORT.md` Section 4.1) proved that prior to this migration:
- `record_lab_payment`: had ACL `{postgres=X,anon=X,authenticated=X,service_role=X}`
- `cancel_lab_payment`: had ACL `{postgres=X,anon=X,authenticated=X,service_role=X}`
- `apply_closing_correction`: had ACL `{postgres=X,anon=X,authenticated=X,service_role=X}`
- `record_split_payment`: had ACL `{postgres=X,authenticated=X,service_role=X}`
- `submit_daily_closing`: had ACL `{postgres=X,authenticated=X,service_role=X}`
- `verify_daily_closing`: had ACL `{postgres=X,authenticated=X,service_role=X}`

#### Safe Rollback Posture & Limitation
A literal restoration of baseline permissions would re-grant `EXECUTE` on payment recording, cancellation, and closing corrections to the unauthenticated `anon` role. This was an unintended legacy vulnerability in early migrations (`20261105000000`).

Therefore, `OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql` explicitly enforces a **Safe Rollback Posture**:
- Baseline function parameter signatures are restored.
- Privileges are granted strictly to `authenticated` and `service_role`.
- `anon` execution remains revoked.
- Commented-out SQL statements are provided in Section 7.1 if an operator explicitly mandates literal pre-migration ACL restoration.

#### RLS Policy Comparison
All 12 RLS policies restored in rollback Section 7 match the empirical preflight catalog rules verbatim:
- `payments`: 4 policies (`no api delete`, `no direct update`, `own or superuser reads`, `superuser inserts directly`).
- `daily_closings`: 4 policies (`no api delete`, `own or superuser reads`, `staff submits own`, `superuser updates`).
- `closing_corrections`: 4 policies (`no delete`, `no update`, `superuser reads`, `superuser inserts own`).

---

## 3. Static Validation Cross-Matrix

```
+---------------------------------------------------------------------------------------------------------+
|                                    STATIC COMPATIBILITY AUDIT                                            |
+---+------------------------------+--------------------+------------------------+------------------------+
| # | Object / Property            | Migration State    | Rollback State         | Verification Result    |
+---+------------------------------+--------------------+------------------------+------------------------+
| 1 | internal schema              | Created (Sec 1)    | Dropped CASCADE (Sec 5)| Safe (0 prior objects) |
| 2 | payments.snapshot_status     | Added DEFAULT open | Preserved (benign)     | Validated              |
| 3 | payments.closing_id          | Added FK closings  | Preserved (benign)     | Validated              |
| 4 | payments.cancelled_at        | Added TIMESTAMPTZ  | Preserved (benign)     | Validated              |
| 5 | daily_closings constraint    | Dropped (Sec 2.1)  | Restored conditionally | Validated              |
| 6 | closing_corrections.cascaded | Added UUID[]       | Preserved (benign)     | Validated              |
| 7 | record_split_payment (10 p)  | Canonical          | Dropped (Sec 3)        | Validated              |
| 8 | record_split_payment (8 p)   | Dropped (Sec 4)    | Restored (Sec 4.1)     | Validated              |
| 9 | submit_daily_closing (5 p)   | Canonical          | Dropped (Sec 3)        | Validated              |
| 10| submit_daily_closing (4 p)   | Dropped (Sec 4)    | Restored (Sec 4.2)     | Validated              |
| 11| record_lab_payment (7 p)     | Canonical          | Dropped (Sec 3)        | Validated              |
| 12| record_lab_payment (6 p)     | Dropped (Sec 4)    | Restored (Sec 4.3)     | Validated              |
| 13| cancel_lab_payment           | Hardened body      | Restored baseline      | Validated              |
| 14| apply_closing_correction     | Production columns | Restored baseline      | Validated              |
| 15| verify_daily_closing         | Status 'approved'  | Status 'approved'      | Validated              |
| 16| anon RPC EXECUTE             | Revoked (Sec 11.1) | Revoked (Sec 7.1)      | Secured                |
| 17| RLS Policies (12 policies)   | Aligned (Sec 11.3) | Aligned (Sec 7.2)      | 100% Preflight match   |
+---+------------------------------+--------------------+------------------------+------------------------+
```

---

## 4. Remaining Risks, Assumptions & Operational Guidelines

1. **Runtime Validation Outstanding:**  
   In compliance with read-only boundaries, these SQL scripts have been checked via static analysis and catalog inspection. Actual transaction execution, trigger firing, and PostgREST RPC dispatch have not been run against the live PostgreSQL database.
2. **PostgREST Schema Cache:**  
   Following execution of the migration or rollback, the Supabase PostgREST schema cache must be reloaded (`NOTIFY pgrst, 'reload schema';`).
3. **Frontend Changes Recommended:**  
   - In `src/lib/dataAccess.ts`, pass `p_nonce` from `recordLabPayment`.
   - In `src/lib/store.ts`, generate `crypto.randomUUID()` in `recordPayment()` before calling the RPC.
   - Cashier closing UI forms can safely remove the "Actual Transfer" input field, as transfers are automatically calculated from payment receipts.

---

## 5. Final Audit Determination

```
================================================================================
                    ENGINEERING DETERMINATION:
              STATIC AUDIT VERIFIED — RUNTIME OUTSTANDING
================================================================================
```

The targeted corrections for UUID cascaded tracking, cascade authorization for approved closings, multi-parameter fallback nonce hashing, advisory serialization, transfer accounting derivation, and rollback security distinctions have been integrated into the standalone SQL deliverables. Runtime deployment may proceed under supervised maintenance windows.
