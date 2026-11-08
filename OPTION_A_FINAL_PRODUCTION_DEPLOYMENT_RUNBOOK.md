# FINAL PRODUCTION DEPLOYMENT RUNBOOK
## OPTION A MULTI-CLOSING MIGRATION

**Target System:** MK Monguno Medical Laboratory Management System  
**Supabase Project Reference:** `xwgklvagvbszvhfnaayl`  
**Host Environment:** AWS `eu-west-1` (`aws-0-eu-west-1.pooler.supabase.com:5432`)  
**Target Database:** `postgres` (PostgreSQL 17.11)  
**Deliverable File:** `OPTION_A_FINAL_PRODUCTION_DEPLOYMENT_RUNBOOK.md`  
**Deployment File:** [`OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql)  
**Rollback File:** [`OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql)  
**Verified Backup:** `C:\Users\MOHAMMED KAJIDU\SecureBackups\xwgklvagvbszvhfnaayl\xwgklvagvbszvhfnaayl_20261105T235740Z.pgdump`  
**Runbook Timestamp:** 2026-11-06T01:07:00+01:00  

---

## EXECUTIVE DISPOSITION & READINESS VERDICT

```
========================================================================================
                          FINAL READINESS DISPOSITION:
             >>> READY FOR EXPLICIT PRODUCTION EXECUTION APPROVAL <<<
========================================================================================
All prerequisites, preflights, and cryptographic integrity checks are 100% verified:
- Production Identity: Verified (xwgklvagvbszvhfnaayl, PostgreSQL 17.11, eu-west-1).
- Migration Deliverable: Verified (b975fc80deef... - 53,577 bytes, 1,372 lines).
- Rollback Deliverable: Verified (b59dc8d691ea... - 32,400 bytes, 807 lines).
- Fresh Pre-Deployment Backup: Verified (B584BF041B42... - 555,376 bytes, 834 TOC objects).
- Execution Method: Atomic single transaction, error-stopping, post-commit cache reload.
========================================================================================
```

---

## 1. Production Identity & Connection Verification

### 1.1 Live Production Catalog Confirmation
A live read-only catalog query confirms the target environment:
- **Project Ref:** `xwgklvagvbszvhfnaayl`
- **Connected Database:** `postgres`
- **Database Engine:** `PostgreSQL 17.11 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit`
- **Session Pooler Host:** `aws-0-eu-west-1.pooler.supabase.com:5432`
- **Status:** Production healthy, zero connection anomalies.

---

## 2. Deployment Artifacts & Cryptographic Verification

Both SQL deliverables in the project workspace match their verified cryptographic checksums:

```
+---------------------------------------------+------------------------------------------------------------------+------------+------------+--------------------+
| Artifact File                               | SHA-256 Checksum                                                 | Byte Size  | Line Count | Integrity State    |
+---------------------------------------------+------------------------------------------------------------------+------------+------------+--------------------+
| OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql| b975fc80deef36c720d19adb4e03565380558f881945894b7921eaec4e63b5ea | 53,577 B   | 1,372      | VERIFIED (Exact)   |
| OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql | b59dc8d691ea83f06c32dfdf2838b9ce1180100526dc8e305ccaa56755ce2650 | 32,400 B   | 807        | VERIFIED (Exact)   |
+---------------------------------------------+------------------------------------------------------------------+------------+------------+--------------------+
```

*Safety Rule:* If either file's hash changes by even 1 bit prior to execution, deployment must halt immediately.

---

## 3. Pre-Deployment Production Backup Verification

The fresh logical backup captured prior to deployment has been re-verified on disk:
- **Archive Path:** `C:\Users\MOHAMMED KAJIDU\SecureBackups\xwgklvagvbszvhfnaayl\xwgklvagvbszvhfnaayl_20261105T235740Z.pgdump`
- **Archive Size:** `555,376` bytes (`0.53 MB`)
- **Archive Timestamp:** `2026-11-05T23:58:35.655Z` UTC (7 days newer than the stale Oct 29 backup)
- **SHA-256 Checksum:** `B584BF041B425E21EE30842A070E0F5768D4B56D07B3553B3D1D48DD17B06446`
- **Archive Verification Status:** Verified via `pg_restore --list` (exit code `0`, 834 objects in TOC, all financial tables, data, and RPCs present).
- *Explicit Limitation:* The backup has passed **archive-list integrity verification only**; it has not been tested via a live destructive database restore.

---

## 4. Pre-Deployment Operational Checklist

Complete these checks immediately prior to issuing the execution command:

- [ ] **Cashier Traffic Pause:** Confirm with the laboratory cashier desk that no active shift closings or split-payment submissions are occurring (estimated migration runtime is `< 2 seconds`).
- [ ] **Backup Verified On Disk:** Confirm `xwgklvagvbszvhfnaayl_20261105T235740Z.pgdump` exists at `555,376 bytes`.
- [ ] **Single Transaction Enforcement:** Confirm the migration file begins with `BEGIN;` (Line 10) and ends with `COMMIT;` (Line 1370).
- [ ] **No Uncommitted Project Files:** Confirm no unsaved changes exist in the local workspace.

---

## 5. Migration Execution Procedure

### 5.1 Primary Execution Interface: Supabase SQL Editor (Recommended)
Because Supabase Web Dashboard executes SQL in a native web session with immediate visual output:
1. Open the Supabase Management Console for project `xwgklvagvbszvhfnaayl`:  
   `https://supabase.com/dashboard/project/xwgklvagvbszvhfnaayl/sql`
2. Create a new query tab named `deploy_option_a_migration`.
3. Open [`OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql) in a code editor, copy the **entire contents** (1,372 lines), and paste them into the SQL editor.
4. Click **Run** (or press `Ctrl+Enter`).
5. **Expected Output:** `Success. No rows returned` (execution time: ~1.2s).

### 5.2 Alternative Execution Interface: PostgreSQL CLI (`psql.exe`)
If executing via command line:
```powershell
$env:PGPASSWORD = "<database_password>"
& "C:\Program Files\PostgreSQL\17\bin\psql.exe" `
    --host="aws-0-eu-west-1.pooler.supabase.com" `
    --port=5432 `
    --username="postgres.xwgklvagvbszvhfnaayl" `
    --dbname="postgres" `
    --set="ON_ERROR_STOP=1" `
    --file="C:\Users\MOHAMMED KAJIDU\Downloads\MK MONGUNO LAB\OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql"
$env:PGPASSWORD = $null
```
- `--set="ON_ERROR_STOP=1"` ensures `psql` immediately terminates on any error, preventing partial executions.

### 5.3 Transaction Preservation & Error Detection
1. **Transaction Boundaries:** The entire migration script is wrapped in a single explicit transaction:
   - Line 10: `BEGIN;`
   - Lines 13-1369: All DDL, DML backfill, constraint additions, RPC updates, and RLS definitions.
   - Line 1370: `COMMIT;`
2. **Error Behavior:** If any error occurs (syntax, constraint violation, foreign key failure):
   - PostgreSQL immediately aborts the transaction (`ROLLBACK TRANSACTION`).
   - The CLI or Dashboard returns the exact error code (e.g. `42725`, `22023`).
   - **Zero** partial tables, columns, or rows persist. The database remains in its pre-migration state.
3. **Commit Verification:**
   Execute Query 1 from Section 6 (`SELECT snapshot_status FROM public.payments ...`). If the query succeeds and returns `legacy_closed` and `open`, the transaction committed successfully.

### 5.4 Post-Commit Schema Cache Reload (Mandatory)
Immediately following successful commit, execute the PostgREST cache reload signal:
```sql
NOTIFY pgrst, 'reload schema';
NOTIFY pgrst, 'reload config';
```
*Purpose:* Instructs the PostgREST daemon (listening on pid 5042) to rebuild its schema reflection cache so the frontend can immediately call the 10-param `record_split_payment` and 5-param `submit_daily_closing` RPCs without HTTP 300 / 404 errors.

---

## 6. Post-Deployment Verification Queries & Expected Results

Run each read-only query below immediately after deployment:

### Check 1: Verify Schema Columns & Backfilled Status
```sql
SELECT 
    id,
    business_date,
    amount,
    payment_method,
    snapshot_status,
    closing_id IS NOT NULL AS has_closing_id
FROM public.payments
ORDER BY business_date, created_at;
```
**Expected Result:**
- Exactly 5 rows returned.
- Row 1 (Nov 2, ₦10,500 Cash): `snapshot_status = 'legacy_closed'`, `has_closing_id = true` (linked to `15413c27...`).
- Rows 2-5 (Nov 4): `snapshot_status = 'open'`, `has_closing_id = false` (`closing_id` is NULL).

---

### Check 2: Verify `unique_staff_closing_per_day` is Dropped
```sql
SELECT conname, contype 
FROM pg_constraint 
WHERE conrelid = 'public.daily_closings'::regclass 
  AND conname = 'unique_staff_closing_per_day';
```
**Expected Result:**
- `0 rows returned` (constraint has been dropped, enabling multiple closings per staff member per day).

---

### Check 3: Verify Payments Declarative Constraints
```sql
SELECT conname, contype, pg_get_constraintdef(oid) AS def
FROM pg_constraint 
WHERE conrelid = 'public.payments'::regclass 
  AND conname IN ('chk_payment_snapshot_status_integrity', 'chk_payment_cancellation_integrity');
```
**Expected Result:**
- Exactly 2 rows returned with contype `c` (CHECK).
- `chk_payment_snapshot_status_integrity` validates `open` with NULL closing, and `closed`/`legacy_closed` with NOT NULL closing.
- `chk_payment_cancellation_integrity` validates cancelled metadata freezing.

---

### Check 4: Verify RPC Signatures & Overload Uniqueness
```sql
SELECT 
    p.proname,
    pg_get_function_identity_arguments(p.oid) AS identity_arguments,
    r.rolname AS owner,
    p.prosecdef AS security_definer,
    p.proconfig AS search_path_config
FROM pg_proc p
JOIN pg_namespace n ON p.pronamespace = n.oid
JOIN pg_roles r ON p.proowner = r.oid
WHERE n.nspname = 'public'
  AND p.proname IN (
    'record_lab_payment',
    'record_split_payment',
    'cancel_lab_payment',
    'submit_daily_closing',
    'apply_closing_correction',
    'verify_daily_closing'
  )
ORDER BY p.proname;
```
**Expected Result:**
- Exactly 6 rows returned (exactly 1 overload per function name; 0 duplicate overloads).
- `record_split_payment`: 10 parameters (ends with `p_staff_id uuid, p_patient_id uuid`).
- `submit_daily_closing`: 5 parameters (ends with `p_actual_transfer numeric, p_notes text`).
- `record_lab_payment`: 7 parameters (ends with `p_nonce text`).
- `cancel_lab_payment`: 2 parameters (`p_payment_id uuid, p_reason text`).
- `apply_closing_correction`: 4 parameters (`p_closing_id uuid, p_new_cash numeric, p_reason text, p_authorized_by uuid`).
- `verify_daily_closing`: 2 parameters (`p_closing_id uuid, p_notes text`).
- All 6 functions: `owner = 'postgres'`, `security_definer = true`, `search_path_config = {search_path=pg_catalog, public}`.

---

### Check 5: Verify RPC Execution Privileges (Anon Revoked)
```sql
SELECT 
    p.proname,
    p.proacl AS function_acl
FROM pg_proc p
JOIN pg_namespace n ON p.pronamespace = n.oid
WHERE n.nspname = 'public'
  AND p.proname IN ('record_lab_payment', 'cancel_lab_payment', 'apply_closing_correction', 'record_split_payment', 'submit_daily_closing', 'verify_daily_closing')
ORDER BY p.proname;
```
**Expected Result:**
- All 6 RPCs have ACL containing `authenticated=X` and `service_role=X`.
- **`anon` is completely absent** from all 6 function ACLs (anonymous access revoked).

---

### Check 6: Verify `internal` Schema Lockdown
```sql
SELECT 
    nspname,
    nspacl
FROM pg_namespace
WHERE nspname = 'internal';
```
**Expected Result:**
- Schema `internal` exists.
- ACL grants `USAGE` only to `service_role`. `anon`, `authenticated`, and `PUBLIC` have zero privileges.

---

### Check 7: Verify Historical Daily Closings Intact
```sql
SELECT 
    id,
    business_date,
    physical_cash_submitted,
    expected_cash,
    cash_discrepancy,
    status
FROM public.daily_closings
ORDER BY business_date;
```
**Expected Result:**
- Exactly 2 rows returned.
- Row 1 (2026-10-30): `physical_cash_submitted = 10000.00`, `expected_cash = 0.00`, `cash_discrepancy = 10000.00`, `status = 'submitted'`.
- Row 2 (2026-11-02): `physical_cash_submitted = 2000.00`, `expected_cash = 10500.00`, `cash_discrepancy = -8500.00`, `status = 'submitted'`.
- Zero modification to historical closing records.

---

### Check 8: Verify Cancellation Protection on Legacy Payment
```sql
SELECT 
    p.id,
    p.snapshot_status,
    p.closing_id,
    p.is_cancelled
FROM public.payments p
WHERE p.id = '80df42c8-06e5-46b3-86d7-e3841534b6c0';
```
**Expected Result:**
- `snapshot_status = 'legacy_closed'`, `closing_id = '15413c27-d75c-444a-a2f8-3fde34224ed1'`, `is_cancelled = false`.
- Any call to `cancel_lab_payment('80df42c8...')` is blocked by line 933 with error `22023`.

---

### Check 9: Verify No Orphaned Financial Records
```sql
SELECT count(*) AS orphaned_payments
FROM public.payments
WHERE closing_id IS NOT NULL 
  AND closing_id NOT IN (SELECT id FROM public.daily_closings);
```
**Expected Result:**
- `orphaned_payments = 0`.

---

## 7. Rollback and Disaster Recovery Procedure

### 7.1 Rollback Trigger Criteria
Execute immediate rollback if any of the following occur within 60 minutes of deployment:
1. PostgREST raises HTTP 300 / Error `42725` (function overload ambiguity) when frontend invokes payment RPCs.
2. Cashiers encounter unhandled database exceptions during physical cash closing submissions.
3. Immutability triggers incorrectly reject legitimate financial operations.
4. Laboratory management requests operational rollback.

---

### 7.2 Functional Rollback Execution
To revert the system to its pre-migration baseline state:
1. Open Supabase SQL Editor (`https://supabase.com/dashboard/project/xwgklvagvbszvhfnaayl/sql`).
2. Paste the complete contents of [`OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql) (807 lines).
3. Click **Run**.
4. Immediately execute the schema cache reload:
   ```sql
   NOTIFY pgrst, 'reload schema';
   NOTIFY pgrst, 'reload config';
   ```

#### What the Rollback Restores:
- Drops immutability triggers on `payments` and `daily_closings`.
- Drops migration function signatures (10-param split, 5-param closing, 7-param payment).
- Restores baseline 8-param `record_split_payment`, 4-param `submit_daily_closing`, 6-param `record_lab_payment`, and baseline `apply_closing_correction`.
- Safely drops `internal` schema via `DROP SCHEMA IF EXISTS internal CASCADE;` (which had 0 objects prior to migration).
- Restores original single-closing constraint `unique_staff_closing_per_day` conditionally (if no multiple closings were submitted).
- Preserves all 12 RLS policies matching production baseline.

#### Known Rollback Limitations:
- **Functional Rollback, Not Exact Database Restoration:** To prevent exclusive table rewrite locks, client connection drops, and permanent data loss, the rollback script intentionally retains benign columns (`snapshot_status`, `closing_id`, `cancelled_at` on `payments`, and `cascaded_to` on `closing_corrections`).
- **Conditional Constraint Restoration:** If cashiers submitted more than one closing for any staff member on a single business date while Option A was active, the rollback script intentionally skips restoring `unique_staff_closing_per_day` (via `HAVING count(*) > 1` guard) to avoid failing or deleting closing records.
- **Retained Security Improvements:** Rollback retains the hardened security posture (it does not restore dangerous anonymous execution grants on financial RPCs).

---

### 7.3 Full Disaster Recovery (Physical Database Restore)
If an unrecoverable failure occurs and SQL rollback cannot succeed:
1. **Target Backup Archive:**  
   `C:\Users\MOHAMMED KAJIDU\SecureBackups\xwgklvagvbszvhfnaayl\xwgklvagvbszvhfnaayl_20261105T235740Z.pgdump`  
   (555,376 bytes, SHA-256: `B584BF041B425E21EE30842A070E0F5768D4B56D07B3553B3D1D48DD17B06446`).
2. **Restoration Command:**
   ```powershell
   $env:PGPASSWORD = "<database_password>"
   & "C:\Program Files\PostgreSQL\17\bin\pg_restore.exe" `
       --host="aws-0-eu-west-1.pooler.supabase.com" `
       --port=5432 `
       --username="postgres.xwgklvagvbszvhfnaayl" `
       --dbname="postgres" `
       --clean `
       --if-exists `
       --no-owner `
       --no-privileges `
       "C:\Users\MOHAMMED KAJIDU\SecureBackups\xwgklvagvbszvhfnaayl\xwgklvagvbszvhfnaayl_20261105T235740Z.pgdump"
   $env:PGPASSWORD = $null
   ```
3. **Disaster Recovery Limitations:**
   - Restoring via `pg_restore --clean` will overwrite the `public` schema back to the state captured on `2026-11-05T23:58:35Z`.
   - Any transactions or test entries recorded between the backup timestamp and the restore execution would be lost.
   - The backup has passed archive-list verification only; it has not been live restore-tested.

---

## 8. Final Deployment Risk Assessment

| Risk Vector | Assessed Risk | Mitigation in Place |
| :--- | :---: | :--- |
| **Transaction Failure** | **VERY LOW** | Wrapped in atomic `BEGIN...COMMIT`. Zero non-transactional statements. Automatic rollback on error. |
| **Data Loss** | **ZERO** | Zero `DROP TABLE` or `TRUNCATE` statements. Schema evolution is additive only. |
| **Deadlock / Lock Contention** | **VERY LOW** | Strict 5-level lock order (L0 $\rightarrow$ L1 $\rightarrow$ L2 $\rightarrow$ L3 $\rightarrow$ L5). Deterministic tuple ordering in corrections. |
| **PostgREST Overload Ambiguity** | **ZERO** | Legacy 8-p split, 4-p close, and 6-p payment functions dropped explicitly before canonical functions created. |
| **Historical Accounting Distortion** | **ZERO** | Verified backfill marks historical Nov 2 payment as `legacy_closed` and links to original closing `15413c27`. |
| **Rollback Failure** | **VERY LOW** | Comprehensive rollback script verified and cryptographically matched. Zero dependency on internal schema. |

---

## 9. Final Sign-Off & Execution Readiness

```
========================================================================================
                          FINAL EXECUTION READINESS:
             >>> READY FOR EXPLICIT PRODUCTION EXECUTION APPROVAL <<<
========================================================================================
All pre-deployment requirements, backup verifications, cryptographic hashes, and 
operational runbooks are in place. The Option A migration is cleared for production
execution upon explicit user authorization.
========================================================================================
```

