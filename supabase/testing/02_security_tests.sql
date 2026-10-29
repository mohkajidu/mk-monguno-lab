-- ==============================================================================
-- MK MONGUNO DIAGNOSTIC LABORATORY — SECURITY TEST SUITE
-- File: supabase/testing/02_security_tests.sql
-- Purpose: Transaction-safe verification of security invariants & RLS policies
-- Execution: Run in Supabase SQL Editor on a dedicated test project.
-- Safety: Uses synthetic UUIDs and prefixes ('TEST-'). Cleans up synthetic data.
-- ==============================================================================

do $$
declare
    -- Synthetic Test IDs (Never use real auth IDs)
    c_superuser_auth uuid := '11111111-1111-1111-1111-111111111111'::uuid;
    c_cashier_auth   uuid := '22222222-2222-2222-2222-222222222222'::uuid;
    c_tech_auth      uuid := '33333333-3333-3333-3333-333333333333'::uuid;

    v_superuser_id   uuid := gen_random_uuid();
    v_cashier_id     uuid := gen_random_uuid();
    v_tech_id        uuid := gen_random_uuid();

    v_patient_id     uuid := gen_random_uuid();
    v_visit_id       uuid := gen_random_uuid();
    v_test_id        uuid := gen_random_uuid();
    v_order_id       uuid := gen_random_uuid();
    v_payment_id     uuid;

    v_total          numeric;
    v_paid           numeric;
    v_balance        numeric;
    v_snapshot       numeric;
    v_existing_su    integer;
    v_rows_affected  integer;
    v_failed_as_expected boolean;
    v_error_msg      text;
    v_error_sqlstate text;
begin
    raise notice '==============================================================================';
    raise notice 'STARTING MK MONGUNO LAB SECURITY SUITE';
    raise notice '==============================================================================';

    -- --------------------------------------------------------------------------
    -- FIXTURE SETUP (Privileged Database Owner Execution)
    -- --------------------------------------------------------------------------
    -- 1. Create synthetic staff profiles
    insert into public.staff_profiles (id, auth_user_id, full_name, role, is_active, can_enter_results, can_review_results)
    values
        (v_superuser_id, c_superuser_auth, 'Test Superuser', 'superuser', true, true, true),
        (v_cashier_id,   c_cashier_auth,   'Test Cashier',   'receptionist', true, false, false),
        (v_tech_id,      c_tech_auth,      'Test Tech',      'lab_technician', true, true, false);

    -- 2. Create synthetic catalogue test (Price = 5,000.00)
    insert into public.lab_tests (id, code, name, category, current_price, is_active)
    values (v_test_id, 'TEST-FBS', 'Test Fasting Blood Sugar', 'Chemistry', 5000.00, true);

    -- 3. Create synthetic patient
    insert into public.patients (id, patient_number, full_name, created_by)
    values (v_patient_id, 'TEST-PAT-001', 'Test Patient Alpha', v_cashier_id);


    -- --------------------------------------------------------------------------
    -- TEST 1: Visit Creation with Forged Financial Values (Trigger Force-Zero)
    -- --------------------------------------------------------------------------
    insert into public.patient_visits (
        id, visit_number, patient_id, total_amount, paid_amount, balance_amount, created_by
    ) values (
        v_visit_id, 'TEST-VN-001', v_patient_id, 99999.00, 50000.00, 49999.00, v_cashier_id
    );

    select total_amount, paid_amount, balance_amount
    into   v_total, v_paid, v_balance
    from   public.patient_visits
    where  id = v_visit_id;

    if v_total = 0.00 and v_paid = 0.00 and v_balance = 0.00 then
        raise notice '[PASS] Test 1: Visit initialization forced zero financials (total=%, paid=%, balance=%)', v_total, v_paid, v_balance;
    else
        raise exception '[FAIL] Test 1: Forged visit financials accepted! (total=%, paid=%, balance=%)', v_total, v_paid, v_balance;
    end if;


    -- --------------------------------------------------------------------------
    -- TEST 2: Payment Before Ordering Tests (Blocked by Zero Balance Gate)
    -- --------------------------------------------------------------------------
    v_failed_as_expected := false;
    v_error_msg := '';
    perform set_config('request.jwt.claim.sub', c_cashier_auth::text, true);

    begin
        perform record_lab_payment(
            p_visit_id       := v_visit_id,
            p_amount         := 5000.00,
            p_payment_method := 'Cash',
            p_receipt_number := 'TEST-REC-001',
            p_business_date  := current_date,
            p_notes          := 'Premature payment test'
        );
    exception
        when others then
            v_error_msg := SQLERRM;
            v_error_sqlstate := SQLSTATE;
            -- Assert the specific expected business rule error (not a syntax or system error)
            if v_error_msg like '%exceeds outstanding visit balance%' then
                v_failed_as_expected := true;
            else
                raise exception '[FAIL] Test 2: Threw unexpected error: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
            end if;
    end;

    if not v_failed_as_expected then
        raise exception '[FAIL] Test 2: record_lab_payment unexpectedly succeeded on visit with zero ordered tests!';
    end if;
    raise notice '[PASS] Test 2: Payment before orders rejected with confirmed invariant: "%"', v_error_msg;


    -- --------------------------------------------------------------------------
    -- TEST 3: Ordered Test Creation & Authoritative Snapshot Stamping
    -- --------------------------------------------------------------------------
    insert into public.ordered_tests (
        id, visit_id, test_id, test_code, test_name, price_snapshot, ordering_staff_id
    ) values (
        v_order_id, v_visit_id, v_test_id, 'TEST-FORGED', 'Fake Test', 1.00, v_cashier_id
    );

    select price_snapshot into v_snapshot from public.ordered_tests where id = v_order_id;
    select total_amount, balance_amount into v_total, v_balance from public.patient_visits where id = v_visit_id;

    if v_snapshot = 5000.00 and v_total = 5000.00 and v_balance = 5000.00 then
        raise notice '[PASS] Test 3: Snapshot stamped catalogue price (5000.00) and reconciled visit total';
    else
        raise exception '[FAIL] Test 3: Snapshot forging permitted! (snapshot=%, visit_total=%)', v_snapshot, v_total;
    end if;


    -- --------------------------------------------------------------------------
    -- TEST 4: Overpayment Rejection
    -- --------------------------------------------------------------------------
    v_failed_as_expected := false;
    v_error_msg := '';
    begin
        perform record_lab_payment(
            p_visit_id       := v_visit_id,
            p_amount         := 6000.00, -- Exceeds 5000.00 balance
            p_payment_method := 'Cash',
            p_receipt_number := 'TEST-REC-002',
            p_business_date  := current_date,
            p_notes          := 'Overpayment test'
        );
    exception
        when others then
            v_error_msg := SQLERRM;
            v_error_sqlstate := SQLSTATE;
            if v_error_msg like '%exceeds outstanding visit balance%' then
                v_failed_as_expected := true;
            else
                raise exception '[FAIL] Test 4: Threw unexpected error: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
            end if;
    end;

    if not v_failed_as_expected then
        raise exception '[FAIL] Test 4: Overpayment was permitted!';
    end if;
    raise notice '[PASS] Test 4: Overpayment correctly blocked with confirmed invariant: "%"', v_error_msg;


    -- --------------------------------------------------------------------------
    -- TEST 5: Valid Partial Payment (Cash)
    -- --------------------------------------------------------------------------
    v_payment_id := record_lab_payment(
        p_visit_id       := v_visit_id,
        p_amount         := 2000.00,
        p_payment_method := 'Cash',
        p_receipt_number := 'TEST-REC-003',
        p_business_date  := current_date,
        p_notes          := 'Partial cash payment'
    );

    select paid_amount, balance_amount into v_paid, v_balance from public.patient_visits where id = v_visit_id;

    if v_paid = 2000.00 and v_balance = 3000.00 then
        raise notice '[PASS] Test 5: Partial payment recorded (paid=%, balance=%)', v_paid, v_balance;
    else
        raise exception '[FAIL] Test 5: Balance incorrect after partial payment! (paid=%, balance=%)', v_paid, v_balance;
    end if;


    -- --------------------------------------------------------------------------
    -- TEST 6: Split Payment (Transfer) & Pending Verification Stamping
    -- --------------------------------------------------------------------------
    perform record_lab_payment(
        p_visit_id       := v_visit_id,
        p_amount         := 3000.00,
        p_payment_method := 'Transfer',
        p_receipt_number := 'TEST-REC-004',
        p_business_date  := current_date,
        p_notes          := 'Balance transfer payment'
    );

    select paid_amount, balance_amount into v_paid, v_balance from public.patient_visits where id = v_visit_id;

    if v_paid = 5000.00 and v_balance = 0.00 then
        raise notice '[PASS] Test 6: Second payment cleared balance (paid=%, balance=%)', v_paid, v_balance;
    else
        raise exception '[FAIL] Test 6: Balance mismatch after split payment! (paid=%, balance=%)', v_paid, v_balance;
    end if;


    -- --------------------------------------------------------------------------
    -- TEST 7: Direct Modification of Financial Columns Blocked by Trigger
    -- --------------------------------------------------------------------------
    v_failed_as_expected := false;
    v_error_msg := '';
    begin
        update public.patient_visits set total_amount = 1000.00 where id = v_visit_id;
    exception
        when others then
            v_error_msg := SQLERRM;
            v_error_sqlstate := SQLSTATE;
            if v_error_msg like '%Direct modification of financial totals on patient_visits is prohibited%' then
                v_failed_as_expected := true;
            else
                raise exception '[FAIL] Test 7: Threw unexpected error: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
            end if;
    end;

    if not v_failed_as_expected then
        raise exception '[FAIL] Test 7: Direct financial column modification permitted!';
    end if;
    raise notice '[PASS] Test 7: Direct total modification blocked with confirmed invariant: "%"', v_error_msg;


    -- --------------------------------------------------------------------------
    -- TEST 8: Order Reduction Below Paid Total Prohibited
    -- --------------------------------------------------------------------------
    v_failed_as_expected := false;
    v_error_msg := '';
    begin
        update public.ordered_tests set status = 'cancelled' where id = v_order_id;
    exception
        when others then
            v_error_msg := SQLERRM;
            v_error_sqlstate := SQLSTATE;
            if v_error_msg like '%new visit total%would be less than amount already paid%' then
                v_failed_as_expected := true;
            else
                raise exception '[FAIL] Test 8: Threw unexpected error: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
            end if;
    end;

    if not v_failed_as_expected then
        raise exception '[FAIL] Test 8: Order cancelled leaving total less than paid amount!';
    end if;
    raise notice '[PASS] Test 8: Cancelling order below paid amount blocked with confirmed invariant: "%"', v_error_msg;


    -- --------------------------------------------------------------------------
    -- TEST 9: Payment Cancellation Workflow (Superuser Only)
    -- --------------------------------------------------------------------------
    perform set_config('request.jwt.claim.sub', c_superuser_auth::text, true);

    perform cancel_lab_payment(
        p_payment_id := v_payment_id,
        p_reason     := 'Patient requested cash refund'
    );

    select paid_amount, balance_amount into v_paid, v_balance from public.patient_visits where id = v_visit_id;

    if v_paid = 3000.00 and v_balance = 2000.00 then
        raise notice '[PASS] Test 9: Payment cancellation restored balance (paid=%, balance=%)', v_paid, v_balance;
    else
        raise exception '[FAIL] Test 9: Balance incorrect after cancellation! (paid=%, balance=%)', v_paid, v_balance;
    end if;


    -- --------------------------------------------------------------------------
    -- TEST 10: Double Cancellation Guard
    -- --------------------------------------------------------------------------
    v_failed_as_expected := false;
    v_error_msg := '';
    begin
        perform cancel_lab_payment(
            p_payment_id := v_payment_id,
            p_reason     := 'Second cancellation attempt'
        );
    exception
        when others then
            v_error_msg := SQLERRM;
            v_error_sqlstate := SQLSTATE;
            if v_error_msg like '%already cancelled%' then
                v_failed_as_expected := true;
            else
                raise exception '[FAIL] Test 10: Threw unexpected error: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
            end if;
    end;

    if not v_failed_as_expected then
        raise exception '[FAIL] Test 10: Double cancellation allowed!';
    end if;
    raise notice '[PASS] Test 10: Repeated cancellation blocked with confirmed invariant: "%"', v_error_msg;


    -- --------------------------------------------------------------------------
    -- TEST 11: Sole Authoritative Writer on Test Price History
    -- --------------------------------------------------------------------------
    update public.lab_tests
    set    current_price = 6000.00
    where  id = v_test_id;

    if exists (
        select 1 from public.test_price_history
        where test_id = v_test_id and previous_price = 5000.00 and new_price = 6000.00
    ) then
        raise notice '[PASS] Test 11: Catalogue update triggered audit record in test_price_history';
    else
        raise exception '[FAIL] Test 11: Trigger failed to record test price history!';
    end if;


    -- --------------------------------------------------------------------------
    -- TEST 12: Direct RLS Enforcement (Executed under SET LOCAL ROLE authenticated)
    -- --------------------------------------------------------------------------
    -- Safely switch session to authenticated role within the local transaction
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', c_cashier_auth::text, true);

    -- 12a. Verify client cannot directly INSERT into test_price_history (blocked by WITH CHECK (false))
    v_failed_as_expected := false;
    v_error_msg := '';
    begin
        insert into public.test_price_history (test_id, previous_price, new_price, changed_by, change_reason)
        values (v_test_id, 1000.00, 2000.00, v_cashier_id, 'Direct client insert bypass attempt');
    exception
        when others then
            v_error_msg := SQLERRM;
            v_error_sqlstate := SQLSTATE;
            if v_error_sqlstate = '42501' or v_error_msg like '%row-level security policy%' then
                v_failed_as_expected := true;
            else
                raise exception '[FAIL] Test 12a: Direct price history insert failed with unexpected error: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
            end if;
    end;

    if not v_failed_as_expected then
        raise exception '[FAIL] Test 12a: Direct client INSERT to test_price_history succeeded under authenticated role!';
    end if;
    raise notice '[PASS] Test 12a: Direct insert to test_price_history denied by RLS under authenticated role';

    -- 12b. Verify client cannot directly UPDATE payments (blocked by USING (false))
    -- Confirm fixture state: v_payment_id exists and is visible to cashier via SELECT
    if v_payment_id is null then
        raise exception '[FAIL] Test 12b fixture error: v_payment_id is null';
    end if;

    if not exists (select 1 from public.payments where id = v_payment_id) then
        raise exception '[FAIL] Test 12b fixture error: payment % is not visible to receiving staff via SELECT', v_payment_id;
    end if;

    update public.payments
    set    notes = 'Tampered via direct client UPDATE'
    where  id = v_payment_id;

    get diagnostics v_rows_affected = row_count;
    if v_rows_affected = 0 then
        raise notice '[PASS] Test 12b: Direct UPDATE on visible payment affected 0 rows (denied by RLS USING (false))';
    else
        raise exception '[FAIL] Test 12b: Direct UPDATE on payments affected % rows under authenticated role!', v_rows_affected;
    end if;

    -- Restore privileged database owner role for remaining checks & cleanup
    reset role;


    -- --------------------------------------------------------------------------
    -- TEST 13: Last Active Superuser Demotion/Deactivation Guard
    -- --------------------------------------------------------------------------
    -- Check how many pre-existing active superusers exist outside synthetic records
    select count(*)
    into   v_existing_su
    from   public.staff_profiles
    where  role = 'superuser'
      and  is_active = true
      and  id <> v_superuser_id;

    if v_existing_su = 0 then
        -- v_superuser_id is the sole active superuser in the database
        v_failed_as_expected := false;
        v_error_msg := '';
        begin
            update public.staff_profiles
            set    is_active = false
            where  id = v_superuser_id;
        exception
            when others then
                v_error_msg := SQLERRM;
                v_error_sqlstate := SQLSTATE;
                if v_error_msg like '%cannot delete, demote, or deactivate the last remaining active superuser%' then
                    v_failed_as_expected := true;
                elsif v_error_msg like '%system must retain%' or v_error_msg like '%superuser%' then
                    -- Matched a related but unexpected message variant — still flag as unexpected
                    raise exception '[FAIL] Test 13: Unexpected superuser-guard message variant: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
                else
                    raise exception '[FAIL] Test 13: Threw unexpected error: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
                end if;
        end;

        if not v_failed_as_expected then
            raise exception '[FAIL] Test 13: Sole active superuser was successfully deactivated!';
        end if;
        raise notice '[PASS] Test 13: Deactivating sole active superuser blocked with confirmed invariant: "%"', v_error_msg;
    else
        -- Pre-existing active superusers exist: do not alter pre-existing accounts
        raise notice '[SKIPPED] Test 13: Pre-existing active superuser(s) detected (count=% outside synthetic). Preserving existing accounts without alteration.', v_existing_su;
    end if;


    -- --------------------------------------------------------------------------
    -- TEST 14 (F-07): Future-Dated Payment Rejection (Africa/Lagos Timezone)
    -- --------------------------------------------------------------------------
    v_failed_as_expected := false;
    v_error_msg := '';
    perform set_config('request.jwt.claim.sub', c_cashier_auth::text, true);

    begin
        perform record_lab_payment(
            p_visit_id       := v_visit_id,
            p_amount         := 100.00,
            p_payment_method := 'Cash',
            p_receipt_number := 'TEST-REC-FUT',
            p_business_date  := (now() AT TIME ZONE 'Africa/Lagos')::date + 1, -- Future date in laboratory timezone
            p_notes          := 'Future date test'
        );
    exception
        when others then
            v_error_msg := SQLERRM;
            v_error_sqlstate := SQLSTATE;
            if v_error_msg like '%Cannot record payment for a future business date%' or v_error_sqlstate = '22023' then
                v_failed_as_expected := true;
            else
                raise exception '[FAIL] Test 14: Threw unexpected error: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
            end if;
    end;

    if not v_failed_as_expected then
        raise exception '[FAIL] Test 14: Future-dated payment was permitted!';
    end if;
    raise notice '[PASS] Test 14: Future-dated payment blocked: "%"', v_error_msg;


    -- --------------------------------------------------------------------------
    -- TEST 15 (F-04): Cancellation on Closed Business Date Rejection
    -- (Uses fresh uncancelled payment fixture and isolated patient/visit)
    -- --------------------------------------------------------------------------
    v_failed_as_expected := false;
    v_error_msg := '';

    declare
        v_t15_pat_id     uuid := gen_random_uuid();
        v_t15_vis_id     uuid := gen_random_uuid();
        v_t15_pay_id     uuid := gen_random_uuid();
        v_t15_closing_id uuid := gen_random_uuid();
        v_today_lagos    date := (now() AT TIME ZONE 'Africa/Lagos')::date;
    begin
        -- Create isolated patient and visit
        insert into public.patients (
            id, patient_number, full_name, phone, gender, created_at
        ) values (
            v_t15_pat_id, 'TEST-PAT-T15', 'Test Patient T15', '08000000015', 'female', now()
        );

        insert into public.patient_visits (
            id, patient_id, visit_number, total_amount, paid_amount, balance_amount, status, created_at
        ) values (
            v_t15_vis_id, v_t15_pat_id, 'VIS-TEST-T15', 5000.00, 5000.00, 0.00, 'in_progress', now()
        );

        -- Insert fresh, valid, uncancelled cash payment received by cashier
        insert into public.payments (
            id, receipt_number, visit_id, patient_id, amount,
            payment_method, receiving_staff_id, receiving_staff_name,
            business_date, is_cancelled, created_at
        ) values (
            v_t15_pay_id, 'REC-T15-001', v_t15_vis_id, v_t15_pat_id, 5000.00,
            'Cash', v_cashier_id, 'Cashier User',
            v_today_lagos, false, now()
        );

        -- Create synthetic closing for cashier on v_today_lagos
        insert into public.daily_closings (
            id, staff_id, staff_name, business_date, physical_cash_submitted, expected_cash, cash_discrepancy, status
        ) values (
            v_t15_closing_id, v_cashier_id, 'Cashier User', v_today_lagos, 5000.00, 5000.00, 0.00, 'submitted'
        );

        perform set_config('request.jwt.claim.sub', c_superuser_auth::text, true);

        begin
            -- Attempt to cancel the uncancelled cash payment (v_t15_pay_id) from the closed business date
            perform cancel_lab_payment(
                p_payment_id := v_t15_pay_id,
                p_reason     := 'Attempt cancel on closed date'
            );
        exception
            when others then
                v_error_msg := SQLERRM;
                v_error_sqlstate := SQLSTATE;
                if v_error_msg like '%daily closing for staff%has already been submitted%' or v_error_sqlstate = '23514' then
                    v_failed_as_expected := true;
                else
                    raise exception '[FAIL] Test 15: Threw unexpected error: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
                end if;
        end;

        if not v_failed_as_expected then
            raise exception '[FAIL] Test 15: Payment cancellation on closed business date was permitted!';
        end if;
        raise notice '[PASS] Test 15: Payment cancellation on closed business date blocked: "%"', v_error_msg;

        -- Clean up Test 15 fixtures immediately
        delete from public.audit_logs where entity_id in (v_t15_pay_id::text, v_t15_vis_id::text, v_t15_closing_id::text);
        delete from public.daily_closings where id = v_t15_closing_id;
        delete from public.payments where id = v_t15_pay_id;
        delete from public.patient_visits where id = v_t15_vis_id;
        delete from public.patients where id = v_t15_pat_id;
    end;


    -- --------------------------------------------------------------------------
    -- TEST 16 (F-05): Approved Result Tampering Rejection by Entry Staff
    -- --------------------------------------------------------------------------
    v_failed_as_expected := false;
    v_error_msg := '';

    -- Privileged setup: insert an approved test result
    declare
        v_res_id uuid := gen_random_uuid();
    begin
        insert into public.test_results (
            id, ordered_test_id, visit_id, patient_id, result_value, status,
            performed_by, reviewed_by, reviewer_name, approved_at
        ) values (
            v_res_id, v_order_id, v_visit_id, v_patient_id, '110 mg/dL', 'approved',
            v_tech_id, v_superuser_id, 'Superuser Admin', now()
        );

        -- Switch to entry technician role (can_enter_results = true, can_review_results = false)
        perform set_config('request.jwt.claim.sub', c_tech_auth::text, true);
        set role authenticated;

        begin
            update public.test_results
            set    result_value = 'Tampered by tech',
                   status = 'draft'
            where  id = v_res_id;
        exception
            when others then
                v_error_msg := SQLERRM;
                v_error_sqlstate := SQLSTATE;
                if v_error_msg like '%Results in approved status cannot be modified or regressed%' or v_error_sqlstate = '42501' then
                    v_failed_as_expected := true;
                else
                    raise exception '[FAIL] Test 16: Threw unexpected error: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
                end if;
        end;

        reset role;
        if not v_failed_as_expected then
            raise exception '[FAIL] Test 16: Entry staff was permitted to tamper with approved result!';
        end if;
        raise notice '[PASS] Test 16: Approved result tampering by entry staff blocked: "%"', v_error_msg;

        -- Clean up synthetic test result
        delete from public.test_results where id = v_res_id;
    end;


    -- --------------------------------------------------------------------------
    -- TEST 17 (F-06): Direct Forged Insert into result_revisions Blocked by RLS
    -- (Uses valid synthetic test_results fixture to reach RLS denial rather than FK error)
    -- --------------------------------------------------------------------------
    v_failed_as_expected := false;
    v_error_msg := '';

    declare
        v_t17_res_id uuid := gen_random_uuid();
        v_t17_rev_id uuid := gen_random_uuid();
    begin
        -- Create a valid test result fixture so foreign key test_result_id is satisfied
        insert into public.test_results (
            id, ordered_test_id, visit_id, patient_id, result_value, status,
            performed_by, created_at
        ) values (
            v_t17_res_id, v_order_id, v_visit_id, v_patient_id, '100 mg/dL', 'draft',
            v_tech_id, now()
        );

        perform set_config('request.jwt.claim.sub', c_superuser_auth::text, true);
        set role authenticated;

        begin
            insert into public.result_revisions (
                id, test_result_id, revision_number, previous_value, new_value,
                reason_for_amendment, amended_by
            ) values (
                v_t17_rev_id, v_t17_res_id, 1, 'Forged Old', 'Forged New',
                'Direct client forge', v_superuser_id
            );
        exception
            when others then
                v_error_msg := SQLERRM;
                v_error_sqlstate := SQLSTATE;
                if v_error_msg like '%violates row-level security policy%' or v_error_sqlstate = '42501' then
                    v_failed_as_expected := true;
                else
                    raise exception '[FAIL] Test 17: Threw unexpected error: % (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
                end if;
        end;

        reset role;
        if not v_failed_as_expected then
            raise exception '[FAIL] Test 17: Direct forged insert into result_revisions was permitted!';
        end if;
        raise notice '[PASS] Test 17: Direct forged insert into result_revisions blocked by RLS: "%"', v_error_msg;

        -- Clean up synthetic test result
        delete from public.test_results where id = v_t17_res_id;
    end;


    -- --------------------------------------------------------------------------
    -- TEST 18A: Payment Recorded Before Closing Is Included in Expected Cash
    -- (Validates serialization invariant: pre-closing payment -> accurate closing)
    -- --------------------------------------------------------------------------
    declare
        v_t18a_pat_id        uuid := gen_random_uuid();
        v_t18a_vis_id        uuid := gen_random_uuid();
        v_t18a_ord_id        uuid := gen_random_uuid();
        v_t18a_pay_id        uuid;
        v_t18a_closing_id    uuid;
        v_t18a_baseline_cash numeric;
        v_t18a_phys_cash     numeric;
        v_t18a_exp_cash      numeric;
        v_t18a_discrepancy   numeric;
        v_today_lagos        date := (now() AT TIME ZONE 'Africa/Lagos')::date;
    begin
        -- Explicitly establish that no unrelated qualifying cash payments exist for cashier/date
        select coalesce(sum(amount), 0.00)
        into   v_t18a_baseline_cash
        from   public.payments
        where  receiving_staff_id = v_cashier_id
          and  business_date = v_today_lagos
          and  payment_method = 'Cash'
          and  is_cancelled = false;

        if v_t18a_baseline_cash > 0.00 then
            raise exception '[FAIL] Test 18A pre-condition violated: % unrelated qualifying cash exists for cashier % on %',
                v_t18a_baseline_cash, v_cashier_id, v_today_lagos;
        end if;

        -- Provision isolated patient and visit for Test 18A
        insert into public.patients (
            id, patient_number, full_name, phone, gender, created_at
        ) values (
            v_t18a_pat_id, 'TEST-PAT-T18A', 'Test Patient T18A', '08000000018', 'female', now()
        );

        insert into public.patient_visits (
            id, patient_id, visit_number, created_by
        ) values (
            v_t18a_vis_id, v_t18a_pat_id, 'VIS-TEST-T18A', v_cashier_id
        );

        -- Authoritative order creation: trigger trg_sync_visit_totals reconciles visit total = 5000.00
        insert into public.ordered_tests (
            id, visit_id, test_id, test_code, test_name, price_snapshot, ordering_staff_id
        ) values (
            v_t18a_ord_id, v_t18a_vis_id, v_test_id, 'TEST-FBS', 'Test Fasting Blood Sugar', 5000.00, v_cashier_id
        );

        -- Record payment under cashier session
        perform set_config('request.jwt.claim.sub', c_cashier_auth::text, true);

        v_t18a_pay_id := record_lab_payment(
            p_visit_id       := v_t18a_vis_id,
            p_amount         := 2500.00,
            p_payment_method := 'Cash',
            p_receipt_number := 'REC-T18A-001',
            p_business_date  := v_today_lagos,
            p_notes          := 'Test 18A pre-closing cash payment'
        );

        -- Submit daily closing for cashier on v_today_lagos (submitting exact 2500.00 cash)
        v_t18a_closing_id := submit_daily_closing(
            p_staff_id      := v_cashier_id,
            p_physical_cash := 2500.00,
            p_business_date := v_today_lagos
        );

        -- Verify physical cash, expected cash, and discrepancy strictly match the fixture
        select physical_cash_submitted, expected_cash, cash_discrepancy
        into   v_t18a_phys_cash, v_t18a_exp_cash, v_t18a_discrepancy
        from   public.daily_closings
        where  id = v_t18a_closing_id;

        if v_t18a_phys_cash = 2500.00 and v_t18a_exp_cash = 2500.00 and v_t18a_discrepancy = 0.00 then
            raise notice '[PASS] Test 18A: Recorded payment successfully included in expected_cash (%) with exact physical cash (%) and zero discrepancy (%)',
                v_t18a_exp_cash, v_t18a_phys_cash, v_t18a_discrepancy;
        else
            raise exception '[FAIL] Test 18A: Closing values mismatch! (physical=%, expected=%, discrepancy=%)',
                v_t18a_phys_cash, v_t18a_exp_cash, v_t18a_discrepancy;
        end if;

        -- Clean up Test 18A closing, payment, order, visit, and patient
        delete from public.audit_logs where entity_id in (v_t18a_pay_id::text, v_t18a_vis_id::text, v_t18a_closing_id::text);
        delete from public.daily_closings where id = v_t18a_closing_id;
        delete from public.payments where id = v_t18a_pay_id;
        delete from public.ordered_tests where id = v_t18a_ord_id;
        delete from public.patient_visits where id = v_t18a_vis_id;
        delete from public.patients where id = v_t18a_pat_id;
    end;


    -- --------------------------------------------------------------------------
    -- TEST 18B: Payment Attempted After Closing Rejection (SQLSTATE 23514)
    -- (Validates serialization invariant: post-closing payment -> rejected)
    -- --------------------------------------------------------------------------
    v_failed_as_expected := false;
    v_error_msg := '';

    declare
        v_t18b_pat_id     uuid := gen_random_uuid();
        v_t18b_vis_id     uuid := gen_random_uuid();
        v_t18b_ord_id     uuid := gen_random_uuid();
        v_t18b_closing_id uuid := gen_random_uuid();
        v_t18b_paid       numeric;
        v_t18b_bal        numeric;
        v_today_lagos     date := (now() AT TIME ZONE 'Africa/Lagos')::date;
    begin
        -- Create isolated patient and visit
        insert into public.patients (
            id, patient_number, full_name, phone, gender, created_at
        ) values (
            v_t18b_pat_id, 'TEST-PAT-T18B', 'Test Patient T18B', '08000000019', 'male', now()
        );

        insert into public.patient_visits (
            id, patient_id, visit_number, created_by
        ) values (
            v_t18b_vis_id, v_t18b_pat_id, 'VIS-TEST-T18B', v_cashier_id
        );

        -- Authoritative order creation: trigger trg_sync_visit_totals establishes visit total = 5000.00
        insert into public.ordered_tests (
            id, visit_id, test_id, test_code, test_name, price_snapshot, ordering_staff_id
        ) values (
            v_t18b_ord_id, v_t18b_vis_id, v_test_id, 'TEST-FBS', 'Test Fasting Blood Sugar', 5000.00, v_cashier_id
        );

        -- Create committed daily closing for cashier on v_today_lagos
        insert into public.daily_closings (
            id, staff_id, staff_name, business_date, physical_cash_submitted, expected_cash, cash_discrepancy, status
        ) values (
            v_t18b_closing_id, v_cashier_id, 'Cashier User', v_today_lagos, 0.00, 0.00, 0.00, 'submitted'
        );

        -- Switch to cashier role
        perform set_config('request.jwt.claim.sub', c_cashier_auth::text, true);

        begin
            -- Attempt to record payment after daily closing has been submitted
            perform record_lab_payment(
                p_visit_id       := v_t18b_vis_id,
                p_amount         := 1000.00,
                p_payment_method := 'Cash',
                p_receipt_number := 'REC-T18B-FAIL',
                p_business_date  := v_today_lagos
            );
        exception
            when others then
                v_error_msg := SQLERRM;
                v_error_sqlstate := SQLSTATE;
                if v_error_sqlstate = '23514' then
                    v_failed_as_expected := true;
                else
                    raise exception '[FAIL] Test 18B: Expected SQLSTATE 23514, got error: "%" (SQLSTATE: %)', v_error_msg, v_error_sqlstate;
                end if;
        end;

        if not v_failed_as_expected then
            raise exception '[FAIL] Test 18B: Payment recording was permitted on an already-closed business date!';
        end if;

        -- Verify no payment record was created
        if exists (select 1 from public.payments where receipt_number = 'REC-T18B-FAIL') then
            raise exception '[FAIL] Test 18B: Payment row was created despite exception!';
        end if;

        -- Verify visit financial totals were not modified (remains 0.00 paid, 5000.00 balance)
        select paid_amount, balance_amount into v_t18b_paid, v_t18b_bal
        from   public.patient_visits
        where  id = v_t18b_vis_id;

        if v_t18b_paid <> 0.00 or v_t18b_bal <> 5000.00 then
            raise exception '[FAIL] Test 18B: Visit financials altered! (paid=%, balance=%)', v_t18b_paid, v_t18b_bal;
        end if;

        raise notice '[PASS] Test 18B: Payment attempt on closed business date rejected (SQLSTATE 23514, visit balance preserved at 5000.00)';

        -- Clean up Test 18B fixtures
        delete from public.audit_logs where entity_id in (v_t18b_vis_id::text, v_t18b_closing_id::text);
        delete from public.daily_closings where id = v_t18b_closing_id;
        delete from public.ordered_tests where id = v_t18b_ord_id;
        delete from public.patient_visits where id = v_t18b_vis_id;
        delete from public.patients where id = v_t18b_pat_id;
    end;


    -- ==========================================================================
    -- TEST 19 SPECIFICATION: Concurrent Multi-Connection Interleaving
    -- ==========================================================================
    -- NOTE: Test 19 cannot be orchestrated within a single SQL transaction block
    -- because PostgreSQL does not support parallel concurrent threads in one DO block.
    -- Test 19 is specified for execution in a staging test harness with 2 distinct connections:
    --
    -- [Connection 1]: BEGIN;
    --                 PERFORM pg_advisory_xact_lock(hashtext('closing_mutex:' || cashier_id || ':' || today));
    --                 SELECT sum(amount) FROM payments WHERE ...; -- reads expected cash
    --                 -- PAUSE without commit
    -- [Connection 2]: SELECT record_lab_payment(...);
    --                 -- BLOCKED: Connection 2 halts on pg_advisory_xact_lock
    -- [Connection 1]: INSERT INTO daily_closings (...);
    --                 COMMIT; -- releases advisory lock
    -- [Connection 2]: Unblocks -> evaluates EXISTS(daily_closings) -> throws SQLSTATE 23514.
    --                 COMMIT/ROLLBACK.
    -- Verification: expected_cash remains 100% consistent with committed payments.
    -- ==========================================================================


    -- --------------------------------------------------------------------------
    -- CLEANUP SYNTHETIC TEST FIXTURES (Privileged Database Owner)
    -- --------------------------------------------------------------------------
    delete from public.audit_logs 
    where staff_id in (v_superuser_id, v_cashier_id, v_tech_id)
       or entity_id in (v_payment_id::text, v_visit_id::text)
       or entity_id in (select id::text from public.payments where visit_id = v_visit_id);

    delete from public.daily_closings where staff_id in (v_superuser_id, v_cashier_id, v_tech_id);
    delete from public.transfer_verifications where payment_id in (select id from public.payments where visit_id = v_visit_id);
    delete from public.payments where visit_id = v_visit_id;
    delete from public.ordered_tests where visit_id = v_visit_id;
    delete from public.patient_visits where id = v_visit_id;
    delete from public.patients where id = v_patient_id;
    delete from public.test_price_history where test_id = v_test_id;
    delete from public.lab_tests where id = v_test_id;
    delete from public.staff_profiles where id in (v_superuser_id, v_cashier_id, v_tech_id);

    raise notice '==============================================================================';
    raise notice 'SECURITY TEST SUITE COMPLETED SUCCESSFULLY: ALL INVARIANTS ENFORCED';
    raise notice '==============================================================================';
end;
$$;
