-- ==============================================================================
-- MK MONGUNO DIAGNOSTIC LABORATORY — DATABASE TESTING PREFLIGHT
-- File: supabase/testing/01_preflight.sql
-- Purpose: Inspect schema objects, snapshot columns, triggers, RLS, and grants
-- Safety: STRICTLY READ-ONLY. Does NOT insert, update, delete, or drop data/schema.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- CHECK 1: Target Environment Safety Gate
-- Enforces 0 patient records and reminds operator to check Project Ref.
-- ------------------------------------------------------------------------------
do $$
declare
    v_db_name text := current_database();
    v_patient_count integer := 0;
begin
    raise notice '==============================================================================';
    raise notice 'PREFLIGHT SAFETY CHECK: Running in database "%"', v_db_name;
    raise notice '==============================================================================';

    if exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'patients') then
        select count(*) into v_patient_count from public.patients;
        if v_patient_count > 0 then
            raise exception 'SAFETY ABORT: Target database contains % existing patient record(s). Automated testing must ONLY be run on a dedicated sandbox database with 0 patient records.', v_patient_count;
        end if;
        raise notice 'Environment safe: Patient count is 0.';
        raise notice 'MANDATORY OPERATOR VERIFICATION: An empty patient table alone does NOT prove this is a disposable sandbox project.';
        raise notice 'Verify that the Project Ref in your Supabase Dashboard URL corresponds to your disposable test environment before proceeding with tests.';
    else
        raise notice 'Notice: Table "patients" not yet created. Ensure migrations have been applied first.';
    end if;
end;
$$;

-- ------------------------------------------------------------------------------
-- CHECK 2: Schema Tables Presence (14 Operational Tables)
-- ------------------------------------------------------------------------------
select 
    expected.table_name,
    case when t.table_name is not null then 'EXISTS' else 'MISSING (FAIL)' end as status,
    case 
        when c.relrowsecurity = true then 'ENABLED' 
        else 'DISABLED (FAIL)' 
    end as rls_status
from (
    values 
        ('lab_settings'),
        ('staff_profiles'),
        ('patients'),
        ('patient_visits'),
        ('lab_tests'),
        ('test_price_history'),
        ('ordered_tests'),
        ('payments'),
        ('transfer_verifications'),
        ('daily_closings'),
        ('closing_corrections'),
        ('test_results'),
        ('result_revisions'),
        ('audit_logs')
) as expected(table_name)
left join information_schema.tables t 
    on t.table_schema = 'public' and t.table_name = expected.table_name
left join pg_class c 
    on c.relname = expected.table_name and c.relnamespace = 'public'::regnamespace
order by expected.table_name;

-- ------------------------------------------------------------------------------
-- CHECK 3: Snapshot Columns Added in Hardening Migration
-- ------------------------------------------------------------------------------
select 
    expected.table_name,
    expected.column_name,
    case when c.column_name is not null then 'PRESENT' else 'MISSING (FAIL)' end as status
from (
    values
        ('payments', 'receiving_staff_name'),
        ('test_price_history', 'changer_name'),
        ('daily_closings', 'staff_name'),
        ('daily_closings', 'reviewer_name'),
        ('closing_corrections', 'authorized_name'),
        ('test_results', 'performer_name'),
        ('test_results', 'reviewer_name'),
        ('test_results', 'releaser_name'),
        ('result_revisions', 'amender_name'),
        ('transfer_verifications', 'verifier_name')
) as expected(table_name, column_name)
left join information_schema.columns c
    on c.table_schema = 'public' 
   and c.table_name = expected.table_name 
   and c.column_name = expected.column_name
order by expected.table_name, expected.column_name;

-- ------------------------------------------------------------------------------
-- CHECK 4: Critical Security Triggers Attached and Enabled
-- ------------------------------------------------------------------------------
select 
    expected.trigger_name,
    expected.table_name,
    case 
        when tg.tgname is not null and tg.tgenabled = 'O' then 'ACTIVE'
        when tg.tgname is not null and tg.tgenabled <> 'O' then 'DISABLED (FAIL)'
        else 'MISSING (FAIL)'
    end as trigger_status
from (
    values
        ('trg_visit_financials', 'patient_visits'),
        ('trg_ordered_tests_snapshot', 'ordered_tests'),
        ('trg_sync_visit_totals', 'ordered_tests'),
        ('trg_protect_test_results_lifecycle', 'test_results'),
        ('trg_audit_lab_tests_price', 'lab_tests'),
        ('trg_staff_last_superuser', 'staff_profiles'),
        ('trg_audit_logs_actor', 'audit_logs')
) as expected(trigger_name, table_name)
left join pg_trigger tg 
    on tg.tgname = expected.trigger_name 
   and tg.tgrelid = ('public.' || expected.table_name)::regclass
order by expected.table_name, expected.trigger_name;

-- ------------------------------------------------------------------------------
-- CHECK 5: Bootstrap Function Access Isolation Gate
-- Directly tests PUBLIC (pseudo-role), anon, authenticated, and service_role.
-- Does NOT query pg_roles for 'public'.
-- ------------------------------------------------------------------------------
select 
    'provision_initial_superuser(uuid, text)' as function_name,
    role_check.role_name as tested_role,
    case 
        when has_function_privilege(role_check.role_name, 'public.provision_initial_superuser(uuid, text)', 'EXECUTE') then 'CAN_EXECUTE'
        else 'EXECUTE_DENIED'
    end as privilege_status,
    case 
        when role_check.role_name in ('public', 'anon', 'authenticated') 
             and has_function_privilege(role_check.role_name, 'public.provision_initial_superuser(uuid, text)', 'EXECUTE')
             then 'INSECURE (FAIL: Public/Client execution permitted!)'
        when role_check.role_name = 'service_role'
             and not has_function_privilege('service_role', 'public.provision_initial_superuser(uuid, text)', 'EXECUTE')
             then 'WARNING (service_role cannot execute)'
        else 'SAFE'
    end as security_assessment
from (
    values ('public'), ('anon'), ('authenticated'), ('service_role')
) as role_check(role_name);

-- ------------------------------------------------------------------------------
-- CHECK 6: Operational RPC Permissions Gate
-- Verifies that authenticated can execute business RPCs but anon cannot.
-- ------------------------------------------------------------------------------
select 
    fn.function_signature,
    case 
        when has_function_privilege('anon', fn.function_signature, 'EXECUTE') then 'INSECURE (anon can execute)'
        else 'SAFE (anon denied)'
    end as anon_status,
    case 
        when has_function_privilege('authenticated', fn.function_signature, 'EXECUTE') then 'SAFE (authenticated granted)'
        else 'FAIL (authenticated denied)'
    end as authenticated_status
from (
    values 
        ('public.record_lab_payment(uuid, numeric, text, text, date, text)'),
        ('public.cancel_lab_payment(uuid, text)'),
        ('public.amend_released_result(uuid, text, text)'),
        ('public.allocate_next_patient_number()')
) as fn(function_signature);

-- ------------------------------------------------------------------------------
-- CHECK 7: Active RLS Policies Count Per Table
-- ------------------------------------------------------------------------------
select 
    tablename,
    count(policyname) as active_policies_count
from pg_policies
where schemaname = 'public'
group by tablename
order by tablename;
