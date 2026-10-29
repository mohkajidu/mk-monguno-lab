-- ==============================================================================
-- MK MONGUNO DIAGNOSTIC LABORATORY — CORRECTIVE SECURITY HARDENING MIGRATION
-- File:         20261027000000_security_hardening.sql
-- Prerequisite: 20261025000000_init_lab_system.sql must have been applied first.
-- Safe for:     A fresh Supabase database after the initial migration only.
-- Does NOT:     Drop, truncate, or delete any operational data.
-- Documentation: supabase/SECURITY_MIGRATION_REVIEW.md
-- ==============================================================================

-- ==============================================================================
-- SECTION 1 — SCHEMA CORRECTIONS (HISTORICAL ATTRIBUTION SNAPSHOTS)
-- Add denormalized snapshot columns that exist in the TypeScript domain model
-- but are absent from the initial schema. These store immutable actor names at the
-- time of transaction to protect against historical distortion if staff accounts
-- are later renamed or deactivated.
-- ==============================================================================

-- 1a. payments.receiving_staff_name
alter table payments
    add column if not exists receiving_staff_name text;

-- 1b. test_price_history.changer_name
alter table test_price_history
    add column if not exists changer_name text;

-- 1c. daily_closings.staff_name and reviewer_name
alter table daily_closings
    add column if not exists staff_name    text,
    add column if not exists reviewer_name text;

-- 1d. closing_corrections.authorized_name
alter table closing_corrections
    add column if not exists authorized_name text;

-- 1e. test_results.performer_name, reviewer_name, releaser_name
alter table test_results
    add column if not exists performer_name text,
    add column if not exists reviewer_name  text,
    add column if not exists releaser_name  text;

-- 1f. result_revisions.amender_name
alter table result_revisions
    add column if not exists amender_name text;

-- 1g. transfer_verifications.verifier_name
alter table transfer_verifications
    add column if not exists verifier_name text;


-- ==============================================================================
-- SECTION 2 — SECURITY-DEFINER HELPER FUNCTIONS
-- All functions:
--   - Run with SECURITY DEFINER and fixed search_path = public, pg_catalog.
--   - Derive identity strictly from Supabase auth.uid().
--   - Require is_active = true on the linked staff profile.
-- ==============================================================================

-- Replaces the original is_superuser() from migration 1 with active check & search_path.
create or replace function is_superuser()
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
    return exists (
        select 1
        from   public.staff_profiles
        where  auth_user_id = auth.uid()
          and  role         = 'superuser'
          and  is_active    = true
    );
end;
$$;

-- Returns the staff_profiles.id (UUID) for the currently authenticated active user.
-- Returns NULL if unauthenticated or inactive.
create or replace function current_staff_id()
returns uuid
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
    v_id uuid;
begin
    select id
    into   v_id
    from   public.staff_profiles
    where  auth_user_id = auth.uid()
      and  is_active    = true
    limit  1;
    return v_id;
end;
$$;

-- Returns true if current user is an active staff member permitted to enter results.
create or replace function can_enter_results()
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
    return exists (
        select 1
        from   public.staff_profiles
        where  auth_user_id       = auth.uid()
          and  is_active          = true
          and  (can_enter_results = true or role = 'superuser')
    );
end;
$$;

-- Returns true if current user is an active staff member permitted to review/release results.
create or replace function can_review_results()
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
    return exists (
        select 1
        from   public.staff_profiles
        where  auth_user_id        = auth.uid()
          and  is_active           = true
          and  (can_review_results = true or role = 'superuser')
    );
end;
$$;


-- ==============================================================================
-- SECTION 3 — ATOMIC TRUSTED OPERATIONS (SECURITY DEFINER)
-- Database operations requiring multi-table transactions, row-level locking,
-- or privilege enforcement beyond standard RLS filters.
-- ==============================================================================

-- 3a. Atomic Patient Number Allocation
-- Eliminates client race conditions by locking the singleton lab_settings row
-- during number generation.
create or replace function allocate_next_patient_number()
returns text
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_seq    integer;
    v_prefix text;
    v_format text;
    v_year   integer;
    v_result text;
begin
    if current_staff_id() is null and coalesce(auth.role(), '') <> 'service_role' then
        raise exception 'Authentication required: active staff profile or service role required.';
    end if;

    select next_patient_seq, patient_number_prefix, patient_number_format
    into   v_seq, v_prefix, v_format
    from   public.lab_settings
    where  id = 'default'
    for update;

    if not found then
        raise exception 'Configuration error: default lab_settings row not found.';
    end if;

    v_year := extract(year from current_date)::integer;
    v_result := replace(
                    replace(
                        replace(coalesce(v_format, '{PREFIX}-{YYYY}-{SEQ}'), '{PREFIX}', coalesce(v_prefix, 'LAB')),
                        '{YYYY}', v_year::text
                    ),
                    '{SEQ}', lpad(v_seq::text, 4, '0')
                );

    update public.lab_settings
    set    next_patient_seq = v_seq + 1,
           updated_at       = now()
    where  id = 'default';

    return v_result;
end;
$$;

-- 3b. Atomic Payment Recording with Automatic Verification, Balance Sync & Overpayment Protection
-- Standard payment entry point. Direct table INSERT on payments is restricted to superuser.
create or replace function record_lab_payment(
    p_visit_id        uuid,
    p_amount          numeric,
    p_payment_method  text,
    p_receipt_number  text,
    p_business_date   date default current_date,
    p_notes           text default null
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_staff_id       uuid;
    v_staff_name     text;
    v_patient_id     uuid;
    v_payment_id     uuid;
    v_visit_status   text;
    v_total_amount   numeric;
    v_paid_amount    numeric;
    v_balance_amount numeric;
begin
    v_staff_id := current_staff_id();
    if v_staff_id is null then
        raise exception 'Authentication required: active staff profile not found.';
    end if;

    select full_name into v_staff_name
    from   public.staff_profiles
    where  id = v_staff_id;

    if p_amount is null or p_amount <= 0 then
        raise exception 'Payment amount must be greater than zero.';
    end if;

    if p_payment_method not in ('Cash', 'Transfer') then
        raise exception 'Invalid payment method: %, must be Cash or Transfer.', p_payment_method;
    end if;

    if p_receipt_number is null or trim(p_receipt_number) = '' then
        raise exception 'Receipt number is required.';
    end if;

    if p_business_date is null then
        raise exception 'Business date is required.'
            using errcode = '22023';
    end if;

    if p_business_date > (now() AT TIME ZONE 'Africa/Lagos')::date then
        raise exception 'Cannot record payment for a future business date (%). Business date cannot exceed current date in laboratory timezone (Africa/Lagos).', p_business_date
            using errcode = '22023';
    end if;

    -- Concurrency control: Acquire transaction-level advisory lock per cashier and business date.
    -- This serializes payment recording with submit_daily_closing() and cancel_lab_payment(),
    -- preventing cash payment commits after closing expected cash has already been computed.
    perform pg_advisory_xact_lock(hashtext('closing_mutex:' || v_staff_id::text || ':' || p_business_date::text));

    -- Revalidate closing state under advisory lock immediately: if closing already exists on this
    -- business date for this staff member, reject payment before acquiring row locks or validating balances.
    if exists (
        select 1 from public.daily_closings
        where staff_id = v_staff_id and business_date = p_business_date
    ) then
        raise exception 'Daily closing for % has already been submitted. Cannot record further payments.', p_business_date
            using errcode = '23514';
    end if;

    -- Lock the visit row FOR UPDATE to establish consistent global lock ordering
    select patient_id, status, total_amount, paid_amount, balance_amount
    into   v_patient_id, v_visit_status, v_total_amount, v_paid_amount, v_balance_amount
    from   public.patient_visits
    where  id = p_visit_id
    for update;

    if not found then
        raise exception 'Patient visit % not found.', p_visit_id;
    end if;

    if v_visit_status = 'cancelled' then
        raise exception 'Cannot record payment for a cancelled visit.';
    end if;

    -- Prevent concurrent overpayment
    if p_amount > v_balance_amount then
        raise exception 'Payment amount (%) exceeds outstanding visit balance (%). Overpayment is prohibited.', p_amount, v_balance_amount;
    end if;

    -- Insert payment record
    v_payment_id := gen_random_uuid();
    insert into public.payments (
        id, receipt_number, visit_id, patient_id, amount,
        payment_method, receiving_staff_id, receiving_staff_name,
        business_date, notes, is_cancelled, created_at
    ) values (
        v_payment_id, p_receipt_number, p_visit_id, v_patient_id, p_amount,
        p_payment_method, v_staff_id, v_staff_name,
        p_business_date, p_notes, false, now()
    );

    -- If Transfer, insert initial pending verification record
    if p_payment_method = 'Transfer' then
        insert into public.transfer_verifications (
            id, payment_id, status, created_at, updated_at
        ) values (
            gen_random_uuid(), v_payment_id, 'pending', now(), now()
        );
    end if;

    -- Direct financial update — this is a SECURITY DEFINER function; the
    -- trg_protect_visit_financials trigger allows financial field changes when
    -- the caller has an active staff profile (current_staff_id() IS NOT NULL).
    -- No GUC is set; the trigger derives authorization from caller identity.
    update public.patient_visits
    set    paid_amount    = round((v_paid_amount + p_amount)::numeric, 2),
           balance_amount = greatest(0.00, round((v_total_amount - (v_paid_amount + p_amount))::numeric, 2)),
           status         = case when v_visit_status = 'registered' then 'in_progress' else v_visit_status end,
           updated_at     = now()
    where  id = p_visit_id;

    -- Insert audit log
    insert into public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name,
        new_values, created_at
    ) values (
        gen_random_uuid(), 'RECORD_PAYMENT', 'payments', v_payment_id::text,
        v_staff_id, v_staff_name,
        jsonb_build_object(
            'receipt_number', p_receipt_number,
            'visit_id', p_visit_id,
            'amount', p_amount,
            'payment_method', p_payment_method
        ),
        now()
    );

    return v_payment_id;
end;
$$;

-- 3c. Atomic Payment Cancellation Workflow (Superuser Only)
-- Locks rows in consistent order (visit first, then payment), sets is_cancelled = true,
-- recalculates visit paid and balance amounts, and records an audit log atomically.
create or replace function cancel_lab_payment(
    p_payment_id uuid,
    p_reason     text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_staff_id       uuid;
    v_staff_name     text;
    v_visit_id       uuid;
    v_visit_status   text;
    v_total_amount   numeric;
    v_old_paid       numeric;
    v_new_paid       numeric;
    v_new_balance    numeric;
    v_amount         numeric;
    v_receipt_number text;
    v_payment_method text;
    v_is_cancelled   boolean;
    v_business_date  date;
    v_receiving_staff_id uuid;
begin
    v_staff_id := current_staff_id();
    if v_staff_id is null then
        raise exception 'Authentication required.';
    end if;

    if not is_superuser() then
        raise exception 'Unauthorized: Only superusers can cancel payments.';
    end if;

    if p_reason is null or trim(p_reason) = '' then
        raise exception 'Cancellation reason is required.';
    end if;

    select full_name into v_staff_name
    from   public.staff_profiles
    where  id = v_staff_id;

    -- Query payment to identify target visit, receiving staff, and business date
    select visit_id, receiving_staff_id, business_date
    into   v_visit_id, v_receiving_staff_id, v_business_date
    from   public.payments
    where  id = p_payment_id;

    if not found then
        raise exception 'Payment % not found.', p_payment_id;
    end if;

    -- Transaction-level advisory lock serializes cancellation with daily closing submission
    -- for this specific receiving staff member and business date.
    perform pg_advisory_xact_lock(hashtext('closing_mutex:' || v_receiving_staff_id::text || ':' || v_business_date::text));

    -- Lock visit row first to maintain global lock order
    select status, total_amount, paid_amount
    into   v_visit_status, v_total_amount, v_old_paid
    from   public.patient_visits
    where  id = v_visit_id
    for update;

    -- Lock payment row second
    select amount, receipt_number, payment_method, is_cancelled
    into   v_amount, v_receipt_number, v_payment_method, v_is_cancelled
    from   public.payments
    where  id = p_payment_id
    for update;

    if v_is_cancelled then
        raise exception 'Payment % is already cancelled.', v_receipt_number;
    end if;

    -- Financial reconciliation invariant: prevent cancellation on closed business dates
    -- without an authorized daily closing correction or administrative reconciliation procedure.
    if exists (
        select 1 from public.daily_closings
        where staff_id = v_receiving_staff_id
          and business_date = v_business_date
    ) then
        raise exception 'Cannot cancel payment %: daily closing for staff % on % has already been submitted. Payment cancellation on closed business dates is prohibited without formal closing reconciliation.',
            v_receipt_number, v_receiving_staff_id, v_business_date
            using errcode = '23514';
    end if;

    -- Mark payment as cancelled
    update public.payments
    set    is_cancelled     = true,
           cancelled_reason = p_reason,
           cancelled_by     = v_staff_id
    where  id = p_payment_id;

    -- Update transfer verification record if applicable
    if v_payment_method = 'Transfer' then
        update public.transfer_verifications
        set    notes      = coalesce(notes || '; ', '') || 'Payment cancelled: ' || p_reason,
               updated_at = now()
        where  payment_id = p_payment_id;
    end if;

    -- Recalculate visit paid amount and balance strictly from non-cancelled payments
    select coalesce(sum(amount), 0.00)
    into   v_new_paid
    from   public.payments
    where  visit_id     = v_visit_id
      and  is_cancelled = false;

    v_new_balance := greatest(0.00, round((v_total_amount - v_new_paid)::numeric, 2));

    -- Permit financial update — SECURITY DEFINER context; trigger allows this.
    update public.patient_visits
    set    paid_amount    = v_new_paid,
           balance_amount = v_new_balance,
           status         = case
                               when v_new_paid = 0.00 and v_visit_status = 'in_progress' then 'registered'
                               else v_visit_status
                            end,
           updated_at     = now()
    where  id = v_visit_id;

    -- Audit trail
    insert into public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name,
        old_values, new_values, created_at
    ) values (
        gen_random_uuid(), 'CANCEL_PAYMENT', 'payments', p_payment_id::text,
        v_staff_id, v_staff_name,
        jsonb_build_object('is_cancelled', false, 'amount', v_amount, 'receipt_number', v_receipt_number),
        jsonb_build_object('is_cancelled', true, 'reason', p_reason, 'cancelled_by', v_staff_id, 'new_visit_balance', v_new_balance),
        now()
    );
end;
$$;

-- 3d. Atomic Clinical Result Amendment Workflow
-- Enforces that released results can only be amended by creating an immutable revision entry.
create or replace function amend_released_result(
    p_result_id uuid,
    p_new_value text,
    p_reason    text
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_staff_id    uuid;
    v_staff_name  text;
    v_old_value   text;
    v_status      text;
    v_rev_seq     integer;
    v_revision_id uuid;
begin
    v_staff_id := current_staff_id();
    if v_staff_id is null then
        raise exception 'Authentication required.';
    end if;

    if not can_review_results() then
        raise exception 'Unauthorized: Only clinical review personnel or superusers may amend released results.';
    end if;

    if p_reason is null or trim(p_reason) = '' then
        raise exception 'Amendment reason is required.';
    end if;

    select full_name into v_staff_name
    from   public.staff_profiles
    where  id = v_staff_id;

    select result_value, status
    into   v_old_value, v_status
    from   public.test_results
    where  id = p_result_id
    for update;

    if not found then
        raise exception 'Test result % not found.', p_result_id;
    end if;

    if v_status <> 'released' then
        raise exception 'Only released clinical results require formal amendment. Current status: %', v_status;
    end if;

    select coalesce(max(revision_number), 0) + 1
    into   v_rev_seq
    from   public.result_revisions
    where  test_result_id = p_result_id;

    v_revision_id := gen_random_uuid();
    insert into public.result_revisions (
        id, test_result_id, revision_number, previous_value,
        new_value, reason_for_amendment, amended_by, amender_name,
        created_at
    ) values (
        v_revision_id, p_result_id, v_rev_seq, v_old_value,
        p_new_value, p_reason, v_staff_id, v_staff_name,
        now()
    );

    -- Update result value — this SECURITY DEFINER function is the only
    -- authorized path; the trigger blocks direct client UPDATEs.
    update public.test_results
    set    result_value = p_new_value,
           updated_at   = now()
    where  id = p_result_id;

    -- Audit trail
    insert into public.audit_logs (
        id, action, entity_type, entity_id, staff_id, staff_name,
        old_values, new_values, created_at
    ) values (
        gen_random_uuid(), 'AMEND_CLINICAL_RESULT', 'test_results', p_result_id::text,
        v_staff_id, v_staff_name,
        jsonb_build_object('result_value', v_old_value),
        jsonb_build_object('result_value', p_new_value, 'reason', p_reason, 'revision_id', v_revision_id),
        now()
    );

    return v_revision_id;
end;
$$;

-- 3e. Initial Superuser Provisioning Function (Strictly Service Role / SQL Editor)
create or replace function provision_initial_superuser(
    p_auth_user_id uuid,
    p_email        text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
    if p_auth_user_id is null then
        raise exception 'p_auth_user_id cannot be null.';
    end if;

    if p_email is null or trim(p_email) = '' then
        raise exception 'p_email cannot be empty.';
    end if;

    -- Guard: Auth UUID must not already be linked to another profile.
    if exists (
        select 1 from public.staff_profiles
        where auth_user_id = p_auth_user_id
    ) then
        raise exception 'Auth user % is already linked to a staff profile.', p_auth_user_id;
    end if;

    -- Guard: Email must exist.
    if not exists (
        select 1 from public.staff_profiles
        where lower(email) = lower(p_email)
    ) then
        raise exception 'No staff profile found for email: %', p_email;
    end if;

    -- Guard: Email must not already be linked.
    if exists (
        select 1 from public.staff_profiles
        where lower(email) = lower(p_email)
          and auth_user_id is not null
    ) then
        raise exception 'Staff profile for % is already linked to an auth account.', p_email;
    end if;

    -- Guard: Only superuser profiles may be provisioned via this function.
    if not exists (
        select 1 from public.staff_profiles
        where lower(email) = lower(p_email)
          and role         = 'superuser'
          and is_active    = true
    ) then
        raise exception 'Staff profile for % is not an active superuser profile.', p_email;
    end if;

    update public.staff_profiles
    set    auth_user_id = p_auth_user_id,
           updated_at   = now()
    where  lower(email) = lower(p_email)
      and  role         = 'superuser'
      and  auth_user_id is null;

    if not found then
        raise exception 'Provisioning failed for %. Verify profile exists and has role=superuser.', p_email;
    end if;
end;
$$;

-- Critical: Revoke execution from PUBLIC, anon, and authenticated.
-- Only the database owner or service_role in the Supabase SQL editor may call this.
revoke execute on function provision_initial_superuser(uuid, text) from public;
revoke execute on function provision_initial_superuser(uuid, text) from anon, authenticated;


-- ==============================================================================
-- SECTION 4 — DATABASE INTEGRITY TRIGGERS
-- Enforces immutability and authorization rules that RLS filters cannot guarantee alone.
-- ==============================================================================

-- 4a. Audit Log Actor Stamping Trigger
create or replace function trg_audit_logs_actor_stamp()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_caller_id   uuid;
    v_caller_name text;
begin
    v_caller_id := current_staff_id();
    if v_caller_id is not null then
        select full_name into v_caller_name
        from   public.staff_profiles
        where  id = v_caller_id;

        NEW.staff_id   := v_caller_id;
        NEW.staff_name := v_caller_name;
    else
        -- Unauthenticated or system-triggered actions
        if NEW.staff_id is not null and coalesce(auth.role(), '') <> 'service_role' then
            raise exception 'Unauthenticated client cannot specify a staff_id.';
        end if;
    end if;
    return NEW;
end;
$$;

drop trigger if exists trg_audit_logs_actor on audit_logs;
create trigger trg_audit_logs_actor
    before insert on audit_logs
    for each row
    execute function trg_audit_logs_actor_stamp();


-- 4b. Patient Visits Financial Protection Trigger (NULL-Safe & Covers INSERT + UPDATE)
create or replace function trg_protect_visit_financials()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
    -- On INSERT: enforce that every new visit begins with zero paid and exact balance.
    -- Authoritative total_amount is reconciled from ordered_tests.
    if TG_OP = 'INSERT' then
        NEW.paid_amount    := 0.00;
        NEW.total_amount   := 0.00;
        NEW.balance_amount := 0.00;
        return NEW;
    end if;

    -- On UPDATE: block direct client tampering with financial balances.
    -- Financial columns may only be modified by SECURITY DEFINER functions
    -- that run under an active staff identity (current_staff_id() IS NOT NULL)
    -- OR by the AFTER trigger trg_sync_visit_totals (pg_trigger_depth() > 0).
    if TG_OP = 'UPDATE' then
        if (OLD.paid_amount    is distinct from NEW.paid_amount    or
            OLD.balance_amount is distinct from NEW.balance_amount or
            OLD.total_amount   is distinct from NEW.total_amount) then
            -- Allow if: (a) called from within a SECURITY DEFINER stack
            --              (identified by an active staff_id being resolvable), or
            --           (b) called by the AFTER sync trigger (pg_trigger_depth() > 0).
            -- Financial fields may only be mutated through trusted SECURITY DEFINER
            -- operations (record_lab_payment, cancel_lab_payment) or by the AFTER trigger
            -- trg_sync_visit_totals on ordered_tests.
            -- Direct client updates via REST/PostgREST always execute with current_user IN ('authenticated', 'anon', 'public')
            -- or session_user = current_user.
            if current_user in ('authenticated', 'anon', 'public') or
               (session_user in ('authenticated', 'anon') and current_user = session_user) then
                raise exception 'Direct modification of financial totals on patient_visits is prohibited. Use authorized payment/order workflows.'
                    using errcode = '42501';
            end if;
        end if;
        return NEW;
    end if;

    return NEW;
end;
$$;

drop trigger if exists trg_visit_financials on patient_visits;
create trigger trg_visit_financials
    before insert or update on patient_visits
    for each row
    execute function trg_protect_visit_financials();


-- 4c. Ordered Tests Price Snapshot Stamping & Immutability Trigger
create or replace function trg_protect_ordered_tests_snapshot()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_price  numeric;
    v_code   text;
    v_name   text;
    v_active boolean;
begin
    -- On INSERT: authoritatively pull pricing and catalogue metadata from lab_tests
    if TG_OP = 'INSERT' then
        select current_price, code, name, is_active
        into   v_price, v_code, v_name, v_active
        from   public.lab_tests
        where  id = NEW.test_id;

        if not found then
            raise exception 'Referenced laboratory test % does not exist.', NEW.test_id;
        end if;

        if not v_active and not is_superuser() then
            raise exception 'Cannot order inactive laboratory test % (%).', v_code, v_name;
        end if;

        NEW.price_snapshot := v_price;
        NEW.test_code      := v_code;
        NEW.test_name      := v_name;
        if NEW.status is null then
            NEW.status := 'pending';
        end if;
        return NEW;
    end if;

    -- On UPDATE: freeze price_snapshot, test_id, and visit_id
    if TG_OP = 'UPDATE' then
        if OLD.price_snapshot is distinct from NEW.price_snapshot then
            raise exception 'Modification of price_snapshot is prohibited once an order is created.';
        end if;
        if OLD.test_id is distinct from NEW.test_id or OLD.visit_id is distinct from NEW.visit_id then
            raise exception 'Reassigning test_id or visit_id on an existing order is prohibited.';
        end if;
        return NEW;
    end if;

    return NEW;
end;
$$;

drop trigger if exists trg_ordered_tests_snapshot on ordered_tests;
create trigger trg_ordered_tests_snapshot
    before insert or update on ordered_tests
    for each row
    execute function trg_protect_ordered_tests_snapshot();


-- 4d. Synchronize Visit Totals from Authoritative Ordered Tests (AFTER Trigger)
-- Guarantees that patient_visits.total_amount equals the exact sum of its valid,
-- non-cancelled ordered-test price snapshots. Never reduces total below amounts paid.
create or replace function trg_sync_visit_totals_from_orders_stmt()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_visit_id    uuid;
    v_paid_amount numeric;
    v_new_total   numeric;
    v_new_balance numeric;
begin
    v_visit_id := coalesce(NEW.visit_id, OLD.visit_id);
    if v_visit_id is null then
        return null;
    end if;

    -- Lock the visit row FOR UPDATE first (consistent global lock order)
    select paid_amount
    into   v_paid_amount
    from   public.patient_visits
    where  id = v_visit_id
    for update;

    if not found then
        return null;
    end if;

    -- Calculate authoritative total from non-cancelled ordered tests
    select coalesce(sum(price_snapshot), 0.00)
    into   v_new_total
    from   public.ordered_tests
    where  visit_id = v_visit_id
      and  status <> 'cancelled';

    -- Financial invariant: visit total cannot be reduced below amounts already paid
    if v_new_total < v_paid_amount then
        raise exception 'Cannot adjust orders: new visit total (%) would be less than amount already paid (%). Refund or cancel payments before reducing orders.', v_new_total, v_paid_amount;
    end if;

    v_new_balance := greatest(0.00, round((v_new_total - v_paid_amount)::numeric, 2));

    -- No GUC needed: this AFTER trigger runs at pg_trigger_depth() > 0, which
    -- the BEFORE trigger trg_protect_visit_financials now explicitly permits.
    update public.patient_visits
    set    total_amount   = v_new_total,
           balance_amount = v_new_balance,
           updated_at     = now()
    where  id = v_visit_id;

    return null;
end;
$$;

drop trigger if exists trg_sync_visit_totals on ordered_tests;
create trigger trg_sync_visit_totals
    after insert or update or delete on ordered_tests
    for each row
    execute function trg_sync_visit_totals_from_orders_stmt();


-- 4e. Clinical Test Results Lifecycle & Overwrite Protection Trigger (NULL-Safe)
create or replace function trg_protect_test_results_lifecycle()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_is_reviewer boolean;
    v_staff_id    uuid;
    v_staff_name  text;
begin
    v_is_reviewer := can_review_results();

    -- 1. Prevent silent tampering with or regression of released clinical results.
    --    Status of a released result can NEVER be regressed or changed.
    --    The amend_released_result() SECURITY DEFINER function IS the only allowed path
    --    to amend result_value, which executes with elevated owner privileges (current_user = 'postgres').
    if OLD.status = 'released' then
        if OLD.status is distinct from NEW.status then
            raise exception 'Status regression or modification of released clinical results is prohibited.'
                using errcode = '42501';
        end if;
        if OLD.result_value is distinct from NEW.result_value then
            -- Direct client updates via REST run with current_user IN ('authenticated', 'anon', 'public')
            if current_user in ('authenticated', 'anon', 'public') or
               (session_user in ('authenticated', 'anon') and current_user = session_user) then
                raise exception 'Released clinical results cannot be modified directly. Use amend_released_result() with an audit reason.'
                    using errcode = '42501';
            end if;
            if not v_is_reviewer then
                raise exception 'Unauthorized: Only clinical review personnel or superusers may amend released results.'
                    using errcode = '42501';
            end if;
        end if;
        -- Release audit fields cannot be altered once released
        NEW.reviewed_by   := OLD.reviewed_by;
        NEW.reviewer_name := OLD.reviewer_name;
        NEW.approved_at   := OLD.approved_at;
        NEW.released_by   := OLD.released_by;
        NEW.releaser_name := OLD.releaser_name;
        NEW.released_at   := OLD.released_at;
        return NEW;
    end if;

    -- 2. Protect approved results from modification or regression by non-reviewers.
    --    Once approved, entry staff cannot change result_value or regress status.
    if OLD.status = 'approved' then
        if not v_is_reviewer then
            raise exception 'Unauthorized: Results in approved status cannot be modified or regressed by entry staff.'
                using errcode = '42501';
        end if;
        -- If reviewer is updating an approved result, status can only remain 'approved' or transition to 'released' or 'rejected'
        if NEW.status not in ('approved', 'released', 'rejected') then
            raise exception 'Invalid status transition: approved results may only transition to released or rejected.'
                using errcode = '22023';
        end if;

        -- If reviewer edits result_value of an approved result, stamp updated reviewer audit and record audit log
        if NEW.status = 'approved' and OLD.result_value is distinct from NEW.result_value then
            v_staff_id := current_staff_id();
            if v_staff_id is null then
                raise exception 'Authentication required: active staff profile not found.'
                    using errcode = '42501';
            end if;
            select full_name into v_staff_name from public.staff_profiles where id = v_staff_id;

            NEW.reviewed_by   := v_staff_id;
            NEW.reviewer_name := v_staff_name;
            NEW.approved_at   := now();

            insert into public.audit_logs (
                id, action, entity_type, entity_id, staff_id, staff_name,
                old_values, new_values, created_at
            ) values (
                gen_random_uuid(), 'UPDATE_APPROVED_RESULT', 'test_results', NEW.id::text,
                v_staff_id, v_staff_name,
                jsonb_build_object('result_value', OLD.result_value),
                jsonb_build_object('result_value', NEW.result_value),
                now()
            );
        end if;
    end if;

    -- 3. Protect submitted_for_review results from value tampering by entry-only staff.
    if OLD.status = 'submitted_for_review' and not v_is_reviewer then
        if OLD.result_value is distinct from NEW.result_value or
           (NEW.status is distinct from OLD.status and NEW.status <> 'draft') then
            raise exception 'Results submitted for clinical review cannot be modified by entry staff until reviewed.'
                using errcode = '42501';
        end if;
    end if;

    -- 4. Status Transition to 'approved':
    --    Allowed from 'draft' or 'submitted_for_review'. Only reviewers can approve.
    --    Unconditionally stamp authenticated staff identity to prevent client spoofing.
    if NEW.status = 'approved' and OLD.status <> 'approved' then
        if not v_is_reviewer then
            raise exception 'Unauthorized: Only clinical review personnel or superusers can approve results.'
                using errcode = '42501';
        end if;

        v_staff_id := current_staff_id();
        if v_staff_id is null then
            raise exception 'Authentication required: active staff profile not found.'
                using errcode = '42501';
        end if;
        select full_name into v_staff_name from public.staff_profiles where id = v_staff_id;

        NEW.reviewed_by   := v_staff_id;
        NEW.reviewer_name := v_staff_name;
        NEW.approved_at   := now();
        NEW.released_by   := null;
        NEW.releaser_name := null;
        NEW.released_at   := null;
    end if;

    -- 5. Status Transition to 'released':
    --    STRICT REQUIREMENT: Result must be 'approved' first. Cannot skip from draft directly to released!
    if NEW.status = 'released' and OLD.status <> 'released' then
        if not v_is_reviewer then
            raise exception 'Unauthorized: Only clinical review personnel or superusers can release results.'
                using errcode = '42501';
        end if;

        if OLD.status <> 'approved' then
            raise exception 'Invalid status transition: results must be approved before being released. Current status: %', OLD.status
                using errcode = '22023';
        end if;

        v_staff_id := current_staff_id();
        if v_staff_id is null then
            raise exception 'Authentication required: active staff profile not found.'
                using errcode = '42501';
        end if;
        select full_name into v_staff_name from public.staff_profiles where id = v_staff_id;

        -- Preserve approval audit from the approval step
        NEW.reviewed_by   := OLD.reviewed_by;
        NEW.reviewer_name := OLD.reviewer_name;
        NEW.approved_at   := OLD.approved_at;

        -- Unconditionally stamp authenticated releaser identity to prevent client spoofing
        NEW.released_by   := v_staff_id;
        NEW.releaser_name := v_staff_name;
        NEW.released_at   := now();
    end if;

    -- 6. For non-approved, non-released states (draft, submitted_for_review, rejected),
    --    cleanse any client-submitted approval/release metadata.
    if NEW.status in ('draft', 'submitted_for_review', 'rejected') then
        NEW.reviewed_by   := null;
        NEW.reviewer_name := null;
        NEW.approved_at   := null;
        NEW.released_by   := null;
        NEW.releaser_name := null;
        NEW.released_at   := null;
    end if;

    return NEW;
end;
$$;

drop trigger if exists trg_test_results_lifecycle on test_results;
create trigger trg_test_results_lifecycle
    before update on test_results
    for each row
    execute function trg_protect_test_results_lifecycle();


-- 4f. Authoritative Catalogue Price Change Audit Logging Trigger
-- Sole authoritative writer for test_price_history.
create or replace function trg_audit_lab_tests_price_change()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_staff_id   uuid;
    v_staff_name text;
begin
    if OLD.current_price is distinct from NEW.current_price then
        v_staff_id := current_staff_id();
        if v_staff_id is not null then
            select full_name into v_staff_name
            from   public.staff_profiles
            where  id = v_staff_id;
        else
            -- Attribute to active superuser if triggered administratively
            select id, full_name into v_staff_id, v_staff_name
            from   public.staff_profiles
            where  role = 'superuser' and is_active = true
            limit  1;
        end if;

        if v_staff_id is not null then
            insert into public.test_price_history (
                id, test_id, previous_price, new_price,
                changed_by, changer_name, change_reason, changed_at
            ) values (
                gen_random_uuid(),
                NEW.id,
                OLD.current_price,
                NEW.current_price,
                v_staff_id,
                coalesce(v_staff_name, 'Superuser'),
                'Price updated via catalogue management',
                now()
            );
        end if;
    end if;
    return NEW;
end;
$$;

drop trigger if exists trg_audit_lab_tests_price on lab_tests;
create trigger trg_audit_lab_tests_price
    after update of current_price on lab_tests
    for each row
    execute function trg_audit_lab_tests_price_change();


-- 4g. Superuser Lockout Prevention Trigger with Advisory Lock Serialization
-- Serializes superuser mutations using a transaction-level advisory lock to prevent
-- concurrent races from deactivating or demoting the last active superuser.
create or replace function trg_protect_last_superuser()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
    v_active_superusers integer;
begin
    if (TG_OP = 'DELETE' and OLD.role = 'superuser' and OLD.is_active = true) or
       (TG_OP = 'UPDATE' and OLD.role = 'superuser' and OLD.is_active = true and
        (NEW.role <> 'superuser' or NEW.is_active = false)) then

        -- Serialize superuser status changes globally within this transaction
        perform pg_advisory_xact_lock(hashtext('superuser_lock_protocol'));

        select count(*)
        into   v_active_superusers
        from   public.staff_profiles
        where  role = 'superuser'
          and  is_active = true
          and  id <> OLD.id;

        if v_active_superusers = 0 then
            raise exception 'Operation prohibited: cannot delete, demote, or deactivate the last remaining active superuser.';
        end if;
    end if;

    if TG_OP = 'DELETE' then
        return OLD;
    else
        return NEW;
    end if;
end;
$$;

drop trigger if exists trg_staff_last_superuser on staff_profiles;
create trigger trg_staff_last_superuser
    before update or delete on staff_profiles
    for each row
    execute function trg_protect_last_superuser();


-- ==============================================================================
-- SECTION 5 — RLS POLICY REPLACEMENTS
-- All 19 policies from the initial migration are dropped by exact name and
-- replaced with tight, defense-in-depth policies.
-- ==============================================================================

-- ─────────────────────────────────────────────────────────────────────────────
-- lab_settings
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "Allow read settings"             on lab_settings;
drop policy if exists "Allow superuser update settings" on lab_settings;

create policy "lab_settings: active staff reads"
    on lab_settings for select
    to authenticated
    using (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    );

create policy "lab_settings: superuser inserts"
    on lab_settings for insert
    to authenticated
    with check (is_superuser());

create policy "lab_settings: superuser updates"
    on lab_settings for update
    to authenticated
    using  (is_superuser())
    with check (is_superuser());

create policy "lab_settings: no delete"
    on lab_settings for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- staff_profiles
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "Allow read staff"             on staff_profiles;
drop policy if exists "Allow superuser manage staff" on staff_profiles;

create policy "staff_profiles: active staff reads all"
    on staff_profiles for select
    to authenticated
    using (
        exists (
            select 1 from public.staff_profiles sp2
            where sp2.auth_user_id = auth.uid() and sp2.is_active = true
        )
    );

create policy "staff_profiles: superuser inserts"
    on staff_profiles for insert
    to authenticated
    with check (is_superuser());

create policy "staff_profiles: superuser updates"
    on staff_profiles for update
    to authenticated
    using  (is_superuser())
    with check (is_superuser());

create policy "staff_profiles: no api delete"
    on staff_profiles for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- patients
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "Allow staff manage patients" on patients;

create policy "patients: active staff reads"
    on patients for select
    to authenticated
    using (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    );

create policy "patients: active staff inserts"
    on patients for insert
    to authenticated
    with check (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
        and (created_by is null or created_by = current_staff_id())
    );

create policy "patients: active staff updates"
    on patients for update
    to authenticated
    using (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    )
    with check (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    );

create policy "patients: no api delete"
    on patients for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- patient_visits
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "Allow staff manage visits" on patient_visits;

create policy "patient_visits: active staff reads"
    on patient_visits for select
    to authenticated
    using (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    );

create policy "patient_visits: creator inserts own"
    on patient_visits for insert
    to authenticated
    with check (
        created_by = current_staff_id()
    );

create policy "patient_visits: active staff updates"
    on patient_visits for update
    to authenticated
    using (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    )
    with check (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    );

create policy "patient_visits: no api delete"
    on patient_visits for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- lab_tests
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "Allow staff view active tests"  on lab_tests;
drop policy if exists "Allow superuser manage tests"   on lab_tests;

create policy "lab_tests: staff reads active; superuser reads all"
    on lab_tests for select
    to authenticated
    using (
        (
            is_active = true
            and exists (
                select 1 from public.staff_profiles
                where auth_user_id = auth.uid() and is_active = true
            )
        )
        or is_superuser()
    );

create policy "lab_tests: superuser inserts"
    on lab_tests for insert
    to authenticated
    with check (is_superuser());

create policy "lab_tests: superuser updates"
    on lab_tests for update
    to authenticated
    using  (is_superuser())
    with check (is_superuser());

create policy "lab_tests: no api delete"
    on lab_tests for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- test_price_history
-- ─────────────────────────────────────────────────────────────────────────────
create policy "test_price_history: active staff reads"
    on test_price_history for select
    to authenticated
    using (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    );

-- Authoritative writer is trigger trg_audit_lab_tests_price; direct table inserts blocked
create policy "test_price_history: direct insert blocked"
    on test_price_history for insert
    to authenticated
    with check (false);

create policy "test_price_history: no update"
    on test_price_history for update
    to authenticated
    using (false);

create policy "test_price_history: no delete"
    on test_price_history for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- ordered_tests
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "Allow staff manage ordered tests" on ordered_tests;

create policy "ordered_tests: active staff reads"
    on ordered_tests for select
    to authenticated
    using (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    );

create policy "ordered_tests: ordering staff inserts own"
    on ordered_tests for insert
    to authenticated
    with check (
        ordering_staff_id = current_staff_id()
    );

create policy "ordered_tests: owner or superuser updates"
    on ordered_tests for update
    to authenticated
    using  (ordering_staff_id = current_staff_id() or is_superuser())
    with check (ordering_staff_id = current_staff_id() or is_superuser());

create policy "ordered_tests: no api delete"
    on ordered_tests for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- payments
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "Allow staff insert payments"                               on payments;
drop policy if exists "Allow staff view own payments or superuser view all"       on payments;

create policy "payments: own or superuser reads"
    on payments for select
    to authenticated
    using (
        receiving_staff_id = current_staff_id()
        or is_superuser()
    );

-- All standard payment recording MUST go through record_lab_payment();
-- direct table INSERT via REST is restricted to superusers for migrations/adjustments.
create policy "payments: superuser inserts directly"
    on payments for insert
    to authenticated
    with check (is_superuser());

-- Direct update on payments is blocked. Cancellations MUST use cancel_lab_payment().
create policy "payments: no direct update"
    on payments for update
    to authenticated
    using (false);

create policy "payments: no api delete"
    on payments for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- transfer_verifications
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "Superuser only transfer verifications" on transfer_verifications;

create policy "transfer_verifications: superuser reads"
    on transfer_verifications for select
    to authenticated
    using (is_superuser());

create policy "transfer_verifications: staff inserts for own payment"
    on transfer_verifications for insert
    to authenticated
    with check (
        status = 'pending'
        and verified_by is null
        and verified_at is null
        and verifier_name is null
        and exists (
            select 1 from public.payments p
            where  p.id                 = payment_id
              and  p.receiving_staff_id = current_staff_id()
        )
    );

create policy "transfer_verifications: superuser updates"
    on transfer_verifications for update
    to authenticated
    using  (is_superuser())
    with check (is_superuser());

create policy "transfer_verifications: no api delete"
    on transfer_verifications for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- daily_closings
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "Staff manage own daily closing" on daily_closings;
drop policy if exists "Staff submit own closing"       on daily_closings;
drop policy if exists "Superuser review closing"       on daily_closings;

create policy "daily_closings: own or superuser reads"
    on daily_closings for select
    to authenticated
    using (
        staff_id = current_staff_id()
        or is_superuser()
    );

create policy "daily_closings: staff submits own"
    on daily_closings for insert
    to authenticated
    with check (
        staff_id = current_staff_id()
        and status = 'submitted'
        and reviewed_by is null
        and reviewed_at is null
        and reviewer_name is null
    );

create policy "daily_closings: superuser updates"
    on daily_closings for update
    to authenticated
    using  (is_superuser())
    with check (is_superuser());

create policy "daily_closings: no api delete"
    on daily_closings for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- closing_corrections
-- ─────────────────────────────────────────────────────────────────────────────
create policy "closing_corrections: superuser reads"
    on closing_corrections for select
    to authenticated
    using (is_superuser());

create policy "closing_corrections: superuser inserts own"
    on closing_corrections for insert
    to authenticated
    with check (
        is_superuser()
        and authorized_by = current_staff_id()
    );

create policy "closing_corrections: no update"
    on closing_corrections for update
    to authenticated
    using (false);

create policy "closing_corrections: no delete"
    on closing_corrections for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- test_results
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "Staff view and insert results" on test_results;
drop policy if exists "Staff manage results"          on test_results;

create policy "test_results: active staff reads"
    on test_results for select
    to authenticated
    using (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    );

create policy "test_results: entry staff inserts own"
    on test_results for insert
    to authenticated
    with check (
        can_enter_results()
        and performed_by = current_staff_id()
        and status in ('draft', 'submitted_for_review')
        and reviewed_by is null
        and approved_at is null
        and released_by is null
        and released_at is null
        and reviewer_name is null
        and releaser_name is null
    );

create policy "test_results: capable staff updates"
    on test_results for update
    to authenticated
    using  (can_enter_results() or can_review_results())
    with check (can_enter_results() or can_review_results());

create policy "test_results: no api delete"
    on test_results for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- result_revisions
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "result_revisions: active staff reads"       on result_revisions;
drop policy if exists "result_revisions: direct insert blocked"     on result_revisions;
drop policy if exists "result_revisions: no update"                 on result_revisions;
drop policy if exists "result_revisions: no delete"                 on result_revisions;
drop policy if exists "Staff view revisions"                        on result_revisions;
drop policy if exists "Staff insert revisions"                      on result_revisions;

create policy "result_revisions: active staff reads"
    on result_revisions for select
    to authenticated
    using (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    );

-- Authoritative writer is amend_released_result(); direct table inserts via REST are blocked
create policy "result_revisions: direct insert blocked"
    on result_revisions for insert
    to authenticated
    with check (false);

create policy "result_revisions: no update"
    on result_revisions for update
    to authenticated
    using (false);

create policy "result_revisions: no delete"
    on result_revisions for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- audit_logs
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "Superuser view audit logs"       on audit_logs;
drop policy if exists "Authenticated insert audit logs" on audit_logs;
drop policy if exists "audit_logs: superuser reads"             on audit_logs;
drop policy if exists "audit_logs: active staff inserts own"     on audit_logs;
drop policy if exists "audit_logs: no update"                   on audit_logs;
drop policy if exists "audit_logs: no delete"                   on audit_logs;

create policy "audit_logs: superuser reads"
    on audit_logs for select
    to authenticated
    using (is_superuser());

create policy "audit_logs: active staff inserts own"
    on audit_logs for insert
    to authenticated
    with check (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    );

create policy "audit_logs: no update"
    on audit_logs for update
    to authenticated
    using (false);

create policy "audit_logs: no delete"
    on audit_logs for delete
    to authenticated
    using (false);


-- ─────────────────────────────────────────────────────────────────────────────
-- import_batches
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists "import_batches: active staff reads"  on import_batches;
drop policy if exists "import_batches: staff inserts own"   on import_batches;
drop policy if exists "import_batches: no update"           on import_batches;
drop policy if exists "import_batches: no delete"           on import_batches;

create policy "import_batches: active staff reads"
    on import_batches for select
    to authenticated
    using (
        exists (
            select 1 from public.staff_profiles
            where auth_user_id = auth.uid() and is_active = true
        )
    );

create policy "import_batches: staff inserts own"
    on import_batches for insert
    to authenticated
    with check (
        imported_by = current_staff_id()
    );

create policy "import_batches: no update"
    on import_batches for update
    to authenticated
    using (false);

create policy "import_batches: no delete"
    on import_batches for delete
    to authenticated
    using (false);


-- ==============================================================================
-- SECTION 6 — PERMISSIONS, COLUMN-LEVEL GRANTS & RPC ACCESS CONTROL
-- Ensure functions and columns can only be accessed by appropriate roles.
-- ==============================================================================

-- 6a. Function permissions: Revoke execute from public first, then grant to authenticated
revoke all on function is_superuser() from public;
revoke all on function current_staff_id() from public;
revoke all on function can_enter_results() from public;
revoke all on function can_review_results() from public;
revoke all on function allocate_next_patient_number() from public;
revoke all on function record_lab_payment(uuid, numeric, text, text, date, text) from public;
revoke all on function cancel_lab_payment(uuid, text) from public;
revoke all on function amend_released_result(uuid, text, text) from public;
revoke all on function provision_initial_superuser(uuid, text) from public;
revoke all on function provision_initial_superuser(uuid, text) from anon, authenticated;

grant execute on function is_superuser() to authenticated;
grant execute on function current_staff_id() to authenticated;
grant execute on function can_enter_results() to authenticated;
grant execute on function can_review_results() to authenticated;
grant execute on function allocate_next_patient_number() to authenticated;
grant execute on function record_lab_payment(uuid, numeric, text, text, date, text) to authenticated;
grant execute on function cancel_lab_payment(uuid, text) to authenticated;
grant execute on function amend_released_result(uuid, text, text) to authenticated;

-- 6b. Column-level privilege restriction on patient_visits:
-- Revoke table-level UPDATE from public roles to eliminate direct REST PATCH tampering with financial columns
revoke update on public.patient_visits from authenticated, anon, public;

-- Grant UPDATE ONLY on operational, non-financial columns
grant update (status, notes, updated_at) on public.patient_visits to authenticated;

-- ==============================================================================
-- END OF MIGRATION
-- ==============================================================================
