# FINAL ACCOUNTING DECISION: LEGACY PAYMENT LINKAGE
## OPTION A MULTI-CLOSING MIGRATION AUDIT

**Target Environment:** Hosted Production Supabase (Project ID: `xwgklvagvbszvhfnaayl`, AWS `eu-west-1`, PostgreSQL 17.11)  
**Deliverable File:** `OPTION_A_LEGACY_PAYMENT_LINKAGE_DECISION.md`  
**Execution Context:** Strictly Read-Only Investigation (Zero SQL Mutations, Zero File Edits)  
**Audit Timestamp:** 2026-11-06T00:46:00+01:00  

---

## EXECUTIVE SUMMARY & FINAL VERDICT

```
========================================================================================
                               FINAL AUDIT VERDICT:
              >>> CORRECTION REQUIRED — SPECIFY THE EXACT MINIMAL CHANGE <<<
========================================================================================
```

### Core Audit Finding
An empirical investigation of production data and migration source code reveals an accounting attribution defect:
1. **The Defect:** In [`OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql#L71-L85), Section 2.3 adds `snapshot_status TEXT DEFAULT 'open'` and `closing_id UUID DEFAULT NULL` to `public.payments`, leaving all existing historical payments initialized as `'open'` and unlinked.
2. **The Consequence on November 2, 2026:**
   - Production contains Closing `15413c27` (`expected_cash = 10,500.00`, submitted at `10:36:15`) and Payment `80df42c8` (`amount = 10,500.00`, created at `10:34:51`).
   - If a subsequent closing were submitted for November 2 under Option A, `submit_daily_closing()` would capture the `'open'` payment `80df42c8` and link it to the **new** closing (`closing_id = new_closing_id`).
   - The historical Closing `15413c27` would be left with **zero linked payment rows** in relational drill-down queries (`SELECT * FROM payments WHERE closing_id = '15413c27'`), while the new closing falsely claims ownership of a payment that was already closed 4 days earlier.
   - Furthermore, because payment `80df42c8` remains `snapshot_status = 'open'`, the cancellation guard in `cancel_lab_payment()` is **bypassed**, allowing a superuser to cancel a payment that is already baked into a historical closing.
3. **The Built-In Infrastructure:** The migration code **already contains full support for `'legacy_closed'`** in its check constraints (`chk_payment_snapshot_status_integrity`), state-machine triggers (`fn_protect_payment_immutability`), and cancellation RPC (`cancel_lab_payment`). The only missing element is a single 6-line deterministic backfill statement in Section 2.3.
4. **The Safe Resolution:** Adding a targeted, deterministic `UPDATE` in Section 2.3 links payment `80df42c8` to its true historical closing `15413c27`, marks it `'legacy_closed'`, restores cancellation immutability, and leaves unclosed payments (November 4) legitimately `'open'`.

---

## 1. Does Linking Historical Payments to a New Closing Create Misleading Attribution?

### Answer: **YES.**

### Empirical Evidence from Production:
1. **Payment Record:**
   - ID: `80df42c8-06e5-46b3-86d7-e3841534b6c0`
   - Business Date: `2026-11-02`
   - Created At: `2026-11-02 10:34:51.945783+00`
   - Amount: `₦10,500.00 Cash`
   - Receiving Staff: `2b1af953-ff2e-4466-a670-11fa471f3ac9` (`sadiqmk`)
2. **Daily Closing Record:**
   - ID: `15413c27-d75c-444a-a2f8-3fde34224ed1`
   - Business Date: `2026-11-02`
   - Submitted At: `2026-11-02 10:36:15.839519+00` (84 seconds after payment creation)
   - Staff ID: `2b1af953-ff2e-4466-a670-11fa471f3ac9` (`sadiqmk`)
   - `physical_cash_submitted`: `₦2,000.00`
   - `expected_cash`: `₦10,500.00`
   - `cash_discrepancy`: `-₦8,500.00`

### Why the Attribution is Misleading:
- When migration Section 2.3 runs without backfill:
  Payment `80df42c8` receives `snapshot_status = 'open'` and `closing_id = NULL`.
- If a cashier or manager submits an incremental closing on November 2:
  - Step 5 of `submit_daily_closing()` queries:
    ```sql
    SELECT id FROM public.payments 
    WHERE receiving_staff_id = '2b1af953...' AND business_date = '2026-11-02' AND snapshot_status = 'open';
    ```
    This query returns `80df42c8`.
  - Step 9 executes:
    ```sql
    UPDATE public.payments SET snapshot_status = 'closed', closing_id = v_closing_id WHERE id = '80df42c8...';
    ```
- **Audit Contradiction:**
  - Closing 1 (`15413c27`, submitted Nov 2 at 10:36) claims `expected_cash = ₦10,500.00`, but has **0 payments** pointing to it.
  - Closing 2 (submitted later) claims to have closed payment `80df42c8`.
  - An auditor reviewing `payments` linked to Closing 2 would conclude that payment `80df42c8` was taken in Shift 2, rather than Shift 1.
  - While Option A's cumulative daily totals (`expected_cash = ₦10,500.00`) match mathematically, the **relational payment-to-shift attribution is corrupted**.

---

## 2. Should Historical Payments Represented in an Existing Closing Be Initialized as `legacy_closed`?

### Answer: **YES.**

### Reasons:
1. **True Historical State:** Payment `80df42c8` was already included in the daily reconciliation of Closing `15413c27`. Marking it `'legacy_closed'` and setting `closing_id = '15413c27...'` represents the ground truth.
2. **Pre-Existing Code Support:** The migration code was explicitly designed for `'legacy_closed'`:
   - **Check Constraint (Line 104):**
     ```sql
     CHECK (
       (snapshot_status = 'open' AND closing_id IS NULL) OR
       (snapshot_status IN ('closed', 'legacy_closed') AND closing_id IS NOT NULL)
     )
     ```
   - **Payment Immutability Trigger (Lines 183, 201, 209):**
     `OLD.snapshot_status IN ('closed', 'legacy_closed')` blocks reopening closed payments and blocks tampering with `closing_id`.
   - **Cancellation Guard (Line 921):**
     `IF v_payment_row.snapshot_status IN ('closed', 'legacy_closed') THEN RAISE EXCEPTION ...` blocks cancelling closed payments.
3. **Clean Shift Separation:**
   - Historical payments closed under the legacy single-closing system are marked `'legacy_closed'`.
   - New payments closed under Option A multi-closing system are marked `'closed'`.
   - Unclosed payments awaiting shift closure (e.g., November 4 payments) remain `'open'`.

---

## 3. Safest Way to Establish the Relationship Without False Attribution

### Live Production Empirical Query:
To determine whether historical payments can be reliably mapped to historical closings, the following read-only query was executed:

```sql
SELECT 
    p.id AS payment_id,
    p.amount,
    p.payment_method,
    p.business_date,
    dc.id AS matched_closing_id,
    dc.physical_cash_submitted,
    dc.expected_cash
FROM public.payments p
JOIN public.daily_closings dc 
  ON p.receiving_staff_id = dc.staff_id 
 AND p.business_date = dc.business_date 
 AND p.created_at <= dc.submitted_at;
```

### Live Catalog Result:
```json
{
  "rows": [
    {
      "payment_id": "80df42c8-06e5-46b3-86d7-e3841534b6c0",
      "amount": "10500.00",
      "payment_method": "Cash",
      "business_date": "2026-11-02",
      "matched_closing_id": "15413c27-d75c-444a-a2f8-3fde34224ed1",
      "physical_cash_submitted": "2000.00",
      "expected_cash": "10500.00"
    }
  ]
}
```

### Proof of 100% Determinism:
1. **Prior Unique Constraint Guarantee:** In the pre-migration schema, `unique_staff_closing_per_day` was strictly enforced. There is **at most one closing** per `(staff_id, business_date)` in historical data. There are never multiple competing historical closings.
2. **Exact Timestamp Precedence:** Payment `80df42c8` was created at `10:34:51`, and Closing `15413c27` was submitted at `10:36:15` (`p.created_at <= dc.submitted_at`).
3. **Exact Amount Match:** Payment `80df42c8` was for ₦10,500.00, and Closing `15413c27` recorded `expected_cash = ₦10,500.00`.
4. **Zero Match on November 4:** November 4 contains 4 payments and **0 closings**. The query matches 0 rows on November 4, guaranteeing that November 4 payments remain `'open'`.
5. **Zero Match on October 30:** October 30 contains 1 closing and **0 payments**.

The relationship is mathematically certain and deterministic.

---

## 4. Exact Minimal Change Required in the Migration

The change is strictly confined to Section 2.3 of [`OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql).

### Exact Code Insertion Point:
Immediately after line 93 (after columns `snapshot_status`, `closing_id`, and `cancelled_at` are added) and before line 96 (before declarative constraints are applied):

```sql
  -- 2.3.1 Authoritative Historical Payment Linkage Backfill
  -- Deterministically link payments that were already closed by an existing single closing
  -- on the same date for the same staff member prior to Option A multi-closing.
  UPDATE public.payments p
  SET snapshot_status = 'legacy_closed',
      closing_id      = dc.id
  FROM public.daily_closings dc
  WHERE p.receiving_staff_id = dc.staff_id
    AND p.business_date = dc.business_date
    AND p.created_at <= dc.submitted_at
    AND p.closing_id IS NULL;
```

### Properties of this Minimal Change:
1. **Safety:** It updates **only 1 row** in production (Payment `80df42c8` on November 2).
2. **Constraint Compliant:** When line 102 executes `ADD CONSTRAINT chk_payment_snapshot_status_integrity`, Payment `80df42c8` satisfies `snapshot_status = 'legacy_closed' AND closing_id IS NOT NULL`.
3. **Unclosed Payments Untouched:** The 4 payments on November 4 remain `snapshot_status = 'open'` and `closing_id = NULL`.
4. **Rollback Compatibility:** [`OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_COMPATIBLE_ROLLBACK.sql) Section 7 already retains `snapshot_status` and `closing_id` as benign columns. Zero changes are required in the rollback script.

---

## 5. Preservation of Option A Business Rules

### Question: Does the proposed treatment preserve Option A's incremental cash submissions and cumulative daily reconciliation?

### Answer: **YES. Perfectly.**

### Mathematical Proof:
In `submit_daily_closing()`:
1. **Cumulative Daily Expected Sales (Step 6):**
   ```sql
   SELECT 
     COALESCE(SUM(amount) FILTER (WHERE lower(trim(payment_method)) = 'cash'), 0.00),
     COALESCE(SUM(amount) FILTER (WHERE lower(trim(payment_method)) IN ('transfer', 'bank transfer', 'pos')), 0.00)
   INTO v_expected_cash, v_expected_transfer
   FROM public.payments
   WHERE receiving_staff_id = v_target_staff_id
     AND business_date = p_business_date
     AND is_cancelled = false;
   ```
   - Step 6 sums **all active payments** on that date regardless of whether their `snapshot_status` is `'closed'`, `'legacy_closed'`, or `'open'`.
   - On November 2, `v_expected_cash` is still `₦10,500.00`.
   - On November 4, `v_expected_cash` is `₦750.00`, and `v_expected_transfer` is `₦9,250.00`.
2. **Incremental Physical Cash Accumulation (Step 7):**
   - `v_prev_cumulative_cash` reads `SUM(physical_cash_submitted)` from `public.daily_closings`.
   - `v_cumulative_cash = v_prev_cumulative_cash + p_physical_cash`.
   - `cash_discrepancy = v_cumulative_cash - v_expected_cash`.
3. **Shift Payment Linkage (Step 5 & Step 9):**
   - Step 5 filters strictly on `snapshot_status = 'open'`.
   - Payment `80df42c8` (now `'legacy_closed'`) is **excluded** from candidate payments for any new shift. It will not be re-linked or stolen by a subsequent closing.
   - Any new payment entered in Shift 2 (having `snapshot_status = 'open'`) is linked to Closing 2.
   - Shift 1 payments point to Closing 1. Shift 2 payments point to Closing 2. Cumulative expected totals remain unbroken.

---

## 6. Preservation of Cancellation Restrictions

### Question: Does it preserve cancellation restrictions for payments already accounted for by historical closings?

### Answer: **YES. It fixes a critical security hole.**

### The Vulnerability in the Uncorrected Migration:
In [`OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql`](file:///c:/Users/MOHAMMED%20KAJIDU/Downloads/MK%20MONGUNO%20LAB/OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql#L920-L925):
```sql
  -- Step 8: State Invariant Checks in cancel_lab_payment()
  IF v_payment_row.snapshot_status IN ('closed', 'legacy_closed') THEN
    RAISE EXCEPTION 'Payment % has already been included in daily closing % and cannot be cancelled',
      p_payment_id, v_payment_row.closing_id USING ERRCODE = '22023';
  END IF;
```
- **Without the Backfill:** Payment `80df42c8` has `snapshot_status = 'open'`.
- A superuser calling `cancel_lab_payment(p_payment_id = '80df42c8...')` would pass Step 8 because `'open'` is not in `('closed', 'legacy_closed')`.
- The payment would be cancelled, altering visit balances and creating a phantom ₦10,500.00 discrepancy against the historical Closing `15413c27`!
- **With the Backfill:** Payment `80df42c8` has `snapshot_status = 'legacy_closed'` and `closing_id = '15413c27...'`.
- `cancel_lab_payment()` detects `'legacy_closed'` and immediately raises:
  `ERROR 22023: Payment 80df42c8-06e5-46b3-86d7-e3841534b6c0 has already been included in daily closing 15413c27-d75c-444a-a2f8-3fde34224ed1 and cannot be cancelled`.
- The financial record is permanently protected against post-closing cancellation.

---

## FINAL DECISION & ACTION PLAN

| Dimension | Decision |
| :--- | :--- |
| **Verdict** | **`CORRECTION REQUIRED — SPECIFY THE EXACT MINIMAL CHANGE`** |
| **Target File to Edit** | `OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql` |
| **Exact Insertion Location** | Section 2.3, line 94 (immediately before Section 2.4) |
| **Statements to Add** | Exactly 1 `UPDATE` statement (8 lines including comments) |
| **Rollback File Impact** | **0 lines modified** (rollback already handles benign columns) |
| **Runtime Impact** | Updates exactly 1 payment row in production; 4 open payments on Nov 4 untouched. |
| **Audit Resolution** | Solves misleading attribution, restores cancellation protection, preserves Option A. |

```
========================================================================================
                          NEXT STEP UPON USER APPROVAL:
Apply the targeted 8-line backfill to Section 2.3 of OPTION_A_PRODUCTION_COMPATIBLE_MIGRATION.sql.
========================================================================================
```

