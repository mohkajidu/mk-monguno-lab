# MK MONGUNO DIAGNOSTIC LABORATORY — Multi-Session Concurrency Test Plan

This document describes the validation protocols for race conditions, row-lock ordering, and transactional serialization that **require two independent, stateful database sessions**.

---

## ⚠️ MANDATORY TOOLING REQUIREMENT

**DO NOT use the Supabase Dashboard Web SQL Editor for interactive multi-session testing.**  
In the Supabase web UI, every click of the "Run" button is a stateless HTTP request; it does not sustain open transaction locks across separate queries.

**Required Environment:**  
Use two persistent, independent database connections:
- **Option 1 (Recommended):** Two terminal windows running `psql`:
  ```bash
  # Terminal 1: Session A
  psql "postgresql://postgres:[PASSWORD]@[HOST]:[PORT]/postgres"
  # In psql: SET statement_timeout = '15s';

  # Terminal 2: Session B
  psql "postgresql://postgres:[PASSWORD]@[HOST]:[PORT]/postgres"
  # In psql: SET statement_timeout = '15s';
  ```
- **Option 2:** A desktop database management client (e.g., DBeaver, TablePlus, pgAdmin) configured to use **Manual Commit** mode with two separate SQL editor consoles on distinct connection threads.

> [!TIP]
> **Safety Timeout:** Always execute `SET statement_timeout = '15s';` in both sessions before starting. This guarantees that if a session crashes or disconnects while holding a row lock, the blocked session will cleanly time out rather than hanging indefinitely.

---

## Concurrency Test 1: Payment vs Order Cancellation (Row-Lock Hierarchy & Overpayment Guard)

### Objective
Verify that concurrent order cancellation and payment recording do not deadlock, overwrite balances, or allow visit totals to drop below amounts already paid.

### Synthetic Fixture Setup (Run in Session A once)
All synthetic IDs are hardcoded to isolate the test from any existing data:
```sql
-- 1. Create synthetic staff profile
insert into public.staff_profiles (id, auth_user_id, full_name, role, is_active)
values ('11111111-cccc-0000-0000-000000000001', '11111111-aaaa-0000-0000-000000000001', 'Concurrency Test Cashier', 'receptionist', true)
on conflict (id) do nothing;

-- 2. Create synthetic patient
insert into public.patients (id, patient_number, full_name, created_by)
values ('22222222-cccc-0000-0000-000000000001', 'CONCUR-PAT-001', 'Concurrency Test Patient', '11111111-cccc-0000-0000-000000000001')
on conflict (id) do nothing;

-- 3. Create synthetic catalogue tests (10,000.00 and 15,000.00)
insert into public.lab_tests (id, code, name, current_price, is_active)
values 
    ('33333333-cccc-0000-0000-000000000001', 'CONCUR-TEST-01', 'Test Chemistry Panel 1', 10000.00, true),
    ('33333333-cccc-0000-0000-000000000002', 'CONCUR-TEST-02', 'Test Chemistry Panel 2', 15000.00, true)
on conflict (id) do nothing;

-- 4. Create synthetic visit
insert into public.patient_visits (id, visit_number, patient_id, created_by)
values ('44444444-cccc-0000-0000-000000000001', 'VN-CONCUR-001', '22222222-cccc-0000-0000-000000000001', '11111111-cccc-0000-0000-000000000001')
on conflict (id) do nothing;

-- 5. Create synthetic orders (Total = 25,000.00)
insert into public.ordered_tests (id, visit_id, test_id, test_code, test_name, price_snapshot, ordering_staff_id)
values 
    ('55555555-cccc-0000-0000-000000000001', '44444444-cccc-0000-0000-000000000001', '33333333-cccc-0000-0000-000000000001', 'CONCUR-TEST-01', 'Test Chemistry Panel 1', 10000.00, '11111111-cccc-0000-0000-000000000001'),
    ('55555555-cccc-0000-0000-000000000002', '44444444-cccc-0000-0000-000000000001', '33333333-cccc-0000-0000-000000000002', 'CONCUR-TEST-02', 'Test Chemistry Panel 2', 15000.00, '11111111-cccc-0000-0000-000000000001')
on conflict (id) do nothing;

-- Verify initial reconciled total
select total_amount, paid_amount, balance_amount 
from public.patient_visits 
where id = '44444444-cccc-0000-0000-000000000001';
-- Must show total_amount = 25000.00, balance_amount = 25000.00, paid_amount = 0.00
```

---

### Step-by-Step Execution Protocol

#### Step 1: Session A initiates payment transaction (Holds lock on `patient_visits`)
In Terminal 1 (Session A), run:
```sql
BEGIN;

-- Set auth context to synthetic cashier
SET LOCAL "request.jwt.claim.sub" = '11111111-aaaa-0000-0000-000000000001';

-- Call payment RPC for NGN 20,000.00
SELECT public.record_lab_payment(
    p_visit_id       := '44444444-cccc-0000-0000-000000000001',
    p_amount         := 20000.00,
    p_payment_method := 'Cash',
    p_receipt_number := 'REC-CONCUR-001',
    p_business_date  := current_date,
    p_notes          := 'Concurrent test payment'
);

-- DO NOT COMMIT YET. Keep transaction open in Terminal 1.
```

#### Step 2: Session B attempts to cancel the NGN 15,000.00 test order
In Terminal 2 (Session B), run:
```sql
-- Attempt to cancel test 2 while Session A holds the lock
UPDATE public.ordered_tests 
SET    status = 'cancelled' 
WHERE  id = '55555555-cccc-0000-0000-000000000002';
```
*Observed Behavior in Terminal 2:*  
The command **hangs (blocks)** immediately. It is waiting for the row-level lock on `patient_visits` acquired by Session A.

#### Step 3: Session A commits the payment
In Terminal 1 (Session A), run:
```sql
COMMIT;
```

#### Step 4: Observe outcome in Session B (Terminal 2)
As soon as Session A commits, Session B unblocks, re-evaluates `patient_visits.paid_amount` (now 20,000.00), compares it with the proposed new total (10,000.00), and **aborts with an exception**:
```text
ERROR: Cannot adjust orders: new visit total (10000.00) would be less than amount already paid (20000.00). Refund or cancel payments before reducing orders.
```
*Conclusion:* Row-lock ordering prevented inconsistent balance reduction below paid amounts.

#### Step 5: Session B Rollback
In Terminal 2 (Session B), clean up the aborted transaction state:
```sql
ROLLBACK;
```

---

## Concurrency Test 2: Competing Payments on Same Visit (Overpayment Prevention)

### Objective
Verify that two cashiers recording payments simultaneously on the same visit cannot overpay the outstanding balance.

### Initial State
Visit `44444444-cccc-0000-0000-000000000001` has:
- `total_amount = 25,000.00`
- `paid_amount = 20,000.00`
- `balance_amount = 5,000.00`

### Execution
1. **Terminal 1 (Session A):**
   ```sql
   BEGIN;
   SET LOCAL "request.jwt.claim.sub" = '11111111-aaaa-0000-0000-000000000001';
   SELECT public.record_lab_payment(
       p_visit_id       := '44444444-cccc-0000-0000-000000000001',
       p_amount         := 4000.00,
       p_payment_method := 'Cash',
       p_receipt_number := 'REC-SPLIT-01',
       p_business_date  := current_date,
       p_notes          := 'Cashier A payment'
   );
   -- DO NOT COMMIT YET
   ```

2. **Terminal 2 (Session B - Run immediately):**
   ```sql
   BEGIN;
   SET LOCAL "request.jwt.claim.sub" = '11111111-aaaa-0000-0000-000000000001';
   SELECT public.record_lab_payment(
       p_visit_id       := '44444444-cccc-0000-0000-000000000001',
       p_amount         := 3000.00,
       p_payment_method := 'Cash',
       p_receipt_number := 'REC-SPLIT-02',
       p_business_date  := current_date,
       p_notes          := 'Cashier B payment'
   );
   ```
   *Observed Behavior in Terminal 2:* Session B hangs waiting for the lock on `patient_visits`.

3. **Terminal 1 (Session A):**
   ```sql
   COMMIT;
   ```

4. **Observe Terminal 2 (Session B):**  
   Session B unblocks, re-reads committed `balance_amount = 1000.00`, compares `3000.00 > 1000.00`, and **aborts**:
   ```text
   ERROR: Payment amount (3000.00) exceeds outstanding visit balance (1000.00). Overpayment is prohibited.
   ```
   Run in Terminal 2:
   ```sql
   ROLLBACK;
   ```

---

## Concurrency Test 3: Last-Active-Superuser Demotion Race

### Objective
Verify that `pg_advisory_xact_lock(hashtext('superuser_lock_protocol'))` globally serializes superuser administrative status changes, preventing concurrent administrator lockout.

### Setup (Two synthetic superusers)
```sql
insert into public.staff_profiles (id, full_name, role, is_active)
values 
    ('66666666-cccc-0000-0000-000000000001', 'Concurrency Admin 1', 'superuser', true),
    ('66666666-cccc-0000-0000-000000000002', 'Concurrency Admin 2', 'superuser', true)
on conflict (id) do nothing;
```

### Execution
1. **Terminal 1 (Session A):**
   ```sql
   BEGIN;
   UPDATE public.staff_profiles 
   SET    is_active = false 
   WHERE  id = '66666666-cccc-0000-0000-000000000002';
   -- Holds advisory lock. DO NOT COMMIT YET.
   ```

2. **Terminal 2 (Session B):**
   ```sql
   BEGIN;
   UPDATE public.staff_profiles 
   SET    is_active = false 
   WHERE  id = '66666666-cccc-0000-0000-000000000001';
   ```
   *Observed Behavior:* Session B immediately blocks on `pg_advisory_xact_lock`.

3. **Terminal 1 (Session A):**
   ```sql
   COMMIT;
   ```

4. **Terminal 2 (Session B):**  
   Session B acquires the advisory lock, queries remaining active superusers (now 0 outside itself), and **aborts**:
   ```text
   ERROR: Operation aborted: system must retain at least one active superuser.
   ```
   Run in Terminal 2:
   ```sql
   ROLLBACK;
   ```

---

## Concurrency Test 4: Payment Recording vs Daily Closing Submission (Test 19 Protocol)

### Objective
Verify that `record_lab_payment()` and `submit_daily_closing()` synchronize on the transaction-scoped advisory mutex `hashtext('closing_mutex:' || staff_id::text || ':' || business_date::text)`. Prove that when Session A holds the mutex during closing calculation, Session B halts until Session A commits, then unblocks and aborts with SQLSTATE `23514`, guaranteeing that no cash payment can commit after closing expected cash has been calculated.

### Setup (Run once in Session A)
```sql
-- 1. Ensure synthetic staff, patient, test, and visit exist
insert into public.staff_profiles (id, auth_user_id, full_name, role, is_active)
values ('11111111-cccc-0000-0000-000000000001', '11111111-aaaa-0000-0000-000000000001', 'Concurrency Cashier', 'receptionist', true)
on conflict (id) do nothing;

insert into public.patients (id, patient_number, full_name, created_by)
values ('22222222-cccc-0000-0000-000000000002', 'CONCUR-PAT-002', 'Closing Race Patient', '11111111-cccc-0000-0000-000000000001')
on conflict (id) do nothing;

insert into public.lab_tests (id, code, name, current_price, is_active)
values ('33333333-cccc-0000-0000-000000000003', 'CONCUR-TEST-03', 'Closing Race Test Panel', 10000.00, true)
on conflict (id) do nothing;

insert into public.patient_visits (id, visit_number, patient_id, created_by)
values ('44444444-cccc-0000-0000-000000000002', 'VN-CONCUR-002', '22222222-cccc-0000-0000-000000000002', '11111111-cccc-0000-0000-000000000001')
on conflict (id) do nothing;

insert into public.ordered_tests (id, visit_id, test_id, test_code, test_name, price_snapshot, ordering_staff_id)
values ('55555555-cccc-0000-0000-000000000003', '44444444-cccc-0000-0000-000000000002', '33333333-cccc-0000-0000-000000000003', 'CONCUR-TEST-03', 'Closing Race Test Panel', 10000.00, '11111111-cccc-0000-0000-000000000001')
on conflict (id) do nothing;

-- 2. Insert baseline uncancelled cash payment (5,000.00)
insert into public.payments (
    id, receipt_number, visit_id, patient_id, amount, payment_method,
    receiving_staff_id, receiving_staff_name, business_date, is_cancelled
) values (
    '77777777-cccc-0000-0000-000000000001', 'REC-BASE-001', '44444444-cccc-0000-0000-000000000002',
    '22222222-cccc-0000-0000-000000000002', 5000.00, 'Cash',
    '11111111-cccc-0000-0000-000000000001', 'Concurrency Cashier', current_date, false
) on conflict (id) do nothing;
```

---

### Step-by-Step Execution Protocol

#### Step 1: Session A (Closing Session) opens transaction & acquires mutex
In Terminal 1 (Session A):
```sql
BEGIN;

-- Lock the closing mutex for cashier on current_date
SELECT pg_advisory_xact_lock(hashtext('closing_mutex:11111111-cccc-0000-0000-000000000001:' || current_date::text));

-- Compute expected cash (reads 5000.00)
SELECT coalesce(sum(amount), 0.00) AS expected_cash_computed
FROM public.payments
WHERE receiving_staff_id = '11111111-cccc-0000-0000-000000000001'
  AND business_date = current_date
  AND payment_method = 'Cash'
  AND is_cancelled = false;

-- PAUSE POINT: DO NOT COMMIT YET. Keep transaction open in Terminal 1.
```

#### Step 2: Session B (Payment Session) attempts payment recording
In Terminal 2 (Session B):
```sql
BEGIN;
SET LOCAL "request.jwt.claim.sub" = '11111111-aaaa-0000-0000-000000000001';

-- Attempt to record payment of 2,000.00 NGN
SELECT public.record_lab_payment(
    p_visit_id       := '44444444-cccc-0000-0000-000000000002',
    p_amount         := 2000.00,
    p_payment_method := 'Cash',
    p_receipt_number := 'REC-RACE-001',
    p_business_date  := current_date,
    p_notes          := 'Race condition payment attempt'
);
```
*Observed Behavior in Terminal 2:*  
The command **immediately hangs (blocks)**. It is suspended awaiting the advisory lock on `closing_mutex`.

#### Step 3: Diagnostic Inspection (Run in a 3rd session or inspect from Session A)
Run the lock diagnostics query to prove Session B is suspended on the advisory lock:
```sql
SELECT 
    l.pid,
    a.usename,
    l.locktype,
    l.mode,
    l.granted,
    case when l.granted then 'HELD (Session A)' else 'WAITING (Session B)' end as lock_status,
    a.query
FROM pg_locks l
JOIN pg_stat_activity a ON l.pid = a.pid
WHERE l.locktype = 'advisory'
  AND l.classid = 0
  AND l.objid = hashtext('closing_mutex:11111111-cccc-0000-0000-000000000001:' || current_date::text);
```
*Expected Output:*
- One row with `granted = true` (`HELD`).
- One row with `granted = false` (`WAITING`).

#### Step 4: Session A commits the daily closing
In Terminal 1 (Session A):
```sql
-- Insert closing record with computed expected_cash = 5000.00
INSERT INTO public.daily_closings (
    id, staff_id, staff_name, business_date, physical_cash_submitted,
    expected_cash, cash_discrepancy, status, submitted_at
) VALUES (
    '88888888-cccc-0000-0000-000000000001', '11111111-cccc-0000-0000-000000000001',
    'Concurrency Cashier', current_date, 5000.00, 5000.00, 0.00, 'submitted', now()
);

COMMIT;
```

#### Step 5: Observe Session B unblocking and rejection
As soon as Session A commits:
1. Session B unblocks.
2. In Session B's new statement snapshot, the `EXISTS (SELECT 1 FROM daily_closings ...)` revalidation check sees the newly committed daily closing row.
3. Session B **aborts immediately with exception**:
   ```text
   ERROR: Daily closing for 2026-10-27 has already been submitted. Cannot record further payments.
   SQLSTATE: 23514
   ```

In Terminal 2 (Session B), clean up aborted transaction:
```sql
ROLLBACK;
```

#### Step 6: Post-Test Verification
Run verification query in Session A:
```sql
-- 1. Verify closing expected_cash remains strictly 5000.00
SELECT physical_cash_submitted, expected_cash, cash_discrepancy, status
FROM public.daily_closings
WHERE id = '88888888-cccc-0000-0000-000000000001';

-- 2. Verify payment REC-RACE-001 was never inserted
SELECT count(*) AS orphaned_payments
FROM public.payments
WHERE receipt_number = 'REC-RACE-001';
-- Must return 0
```
*Conclusion:* Tripartite advisory lock protocol prevented financial ledger inconsistency under concurrent race conditions.

---

## Cleanup (Run in Session A after all tests conclude)
Deletes strictly the synthetic records created for concurrency testing:
```sql
delete from public.audit_logs where entity_id in (
    '44444444-cccc-0000-0000-000000000001', '44444444-cccc-0000-0000-000000000002',
    'REC-CONCUR-001', 'REC-SPLIT-01', 'REC-BASE-001', '88888888-cccc-0000-0000-000000000001'
);
delete from public.daily_closings where id = '88888888-cccc-0000-0000-000000000001';
delete from public.payments where visit_id in ('44444444-cccc-0000-0000-000000000001', '44444444-cccc-0000-0000-000000000002');
delete from public.ordered_tests where visit_id in ('44444444-cccc-0000-0000-000000000001', '44444444-cccc-0000-0000-000000000002');
delete from public.patient_visits where id in ('44444444-cccc-0000-0000-000000000001', '44444444-cccc-0000-0000-000000000002');
delete from public.patients where id in ('22222222-cccc-0000-0000-000000000001', '22222222-cccc-0000-0000-000000000002');
delete from public.lab_tests where id in (
    '33333333-cccc-0000-0000-000000000001', '33333333-cccc-0000-0000-000000000002', '33333333-cccc-0000-0000-000000000003'
);
delete from public.staff_profiles where id in (
    '11111111-cccc-0000-0000-000000000001', '66666666-cccc-0000-0000-000000000001', '66666666-cccc-0000-0000-000000000002'
);
```
