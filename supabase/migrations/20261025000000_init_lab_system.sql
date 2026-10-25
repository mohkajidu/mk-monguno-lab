-- ==============================================================================
-- MEDICAL DIAGNOSTIC LABORATORY MANAGEMENT SYSTEM — DATABASE SCHEMA & RLS
-- ==============================================================================

-- 1. EXTENSIONS
create extension if not exists "uuid-ossp";

-- 2. LAB SETTINGS & BRANDING CONFIGURATION
create table if not exists lab_settings (
    id text primary key default 'default',
    lab_name text not null default 'Medical Diagnostic Laboratory',
    lab_tagline text default 'Excellence in Clinical Diagnostics',
    lab_address text default 'Laboratory Complex, Diagnostic Division',
    lab_phone text default '+234 800 000 0000',
    lab_email text default 'info@medicallab.org',
    patient_number_prefix text not null default 'LAB',
    patient_number_format text not null default '{PREFIX}-{YYYY}-{SEQ}',
    next_patient_seq integer not null default 1001,
    currency_code text not null default 'NGN',
    currency_symbol text not null default '₦',
    business_day_cutoff_hour integer not null default 0,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

-- Insert default row if not exists
insert into lab_settings (id, lab_name)
values ('default', 'Medical Diagnostic Laboratory')
on conflict (id) do nothing;

-- 3. STAFF PROFILES & RBAC
create table if not exists staff_profiles (
    id uuid primary key default gen_random_uuid(),
    auth_user_id uuid unique,
    email text unique not null,
    full_name text not null,
    role text not null check (role in ('superuser', 'normal_user')),
    is_active boolean not null default true,
    can_enter_results boolean not null default false,
    can_review_results boolean not null default false,
    phone text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_staff_email on staff_profiles(email);
create index if not exists idx_staff_role on staff_profiles(role);

-- 4. AUDIT LOGS FOR SENSITIVE ACTIONS
create table if not exists audit_logs (
    id uuid primary key default gen_random_uuid(),
    action text not null,
    entity_type text not null,
    entity_id text,
    staff_id uuid references staff_profiles(id),
    staff_name text,
    old_values jsonb,
    new_values jsonb,
    ip_address text,
    created_at timestamptz not null default now()
);

create index if not exists idx_audit_entity on audit_logs(entity_type, entity_id);
create index if not exists idx_audit_staff on audit_logs(staff_id);
create index if not exists idx_audit_created on audit_logs(created_at desc);

-- 5. PATIENTS
create table if not exists patients (
    id uuid primary key default gen_random_uuid(),
    patient_number text unique not null,
    full_name text not null,
    date_of_birth date,
    age_years integer,
    gender text not null check (gender in ('Male', 'Female', 'Other', 'Unknown')) default 'Unknown',
    phone text,
    email text,
    address text,
    emergency_contact text,
    created_by uuid references staff_profiles(id),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_patients_number on patients(patient_number);
create index if not exists idx_patients_name on patients(full_name);
create index if not exists idx_patients_phone on patients(phone);

-- 6. PATIENT VISITS
create table if not exists patient_visits (
    id uuid primary key default gen_random_uuid(),
    visit_number text unique not null,
    patient_id uuid not null references patients(id) on delete restrict,
    visit_date date not null default current_date,
    status text not null check (status in ('registered', 'in_progress', 'completed', 'cancelled')) default 'registered',
    total_amount numeric(14,2) not null default 0.00,
    paid_amount numeric(14,2) not null default 0.00,
    balance_amount numeric(14,2) not null default 0.00,
    notes text,
    created_by uuid not null references staff_profiles(id),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_visits_patient on patient_visits(patient_id);
create index if not exists idx_visits_date on patient_visits(visit_date desc);
create index if not exists idx_visits_number on patient_visits(visit_number);

-- 7. LABORATORY TEST CATALOGUE
create table if not exists lab_tests (
    id uuid primary key default gen_random_uuid(),
    code text unique not null,
    name text not null,
    category text not null default 'General',
    current_price numeric(14,2) not null check (current_price >= 0),
    is_active boolean not null default true,
    sample_type text default 'Whole Blood',
    result_format text not null check (result_format in ('numeric', 'qualitative', 'descriptive', 'multivalue')) default 'qualitative',
    reference_range text,
    unit text,
    default_template text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_lab_tests_code on lab_tests(code);
create index if not exists idx_lab_tests_active on lab_tests(is_active);

-- 8. TEST PRICE HISTORY
create table if not exists test_price_history (
    id uuid primary key default gen_random_uuid(),
    test_id uuid not null references lab_tests(id) on delete cascade,
    previous_price numeric(14,2) not null,
    new_price numeric(14,2) not null,
    changed_by uuid not null references staff_profiles(id),
    change_reason text,
    changed_at timestamptz not null default now()
);

create index if not exists idx_price_history_test on test_price_history(test_id);

-- 9. ORDERED TESTS (WITH EXACT PRICE SNAPSHOT)
create table if not exists ordered_tests (
    id uuid primary key default gen_random_uuid(),
    visit_id uuid not null references patient_visits(id) on delete cascade,
    test_id uuid not null references lab_tests(id) on delete restrict,
    test_code text not null,
    test_name text not null,
    price_snapshot numeric(14,2) not null check (price_snapshot >= 0),
    status text not null check (status in ('pending', 'sample_collected', 'in_progress', 'completed', 'cancelled')) default 'pending',
    ordering_staff_id uuid not null references staff_profiles(id),
    cancelled_reason text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_ordered_tests_visit on ordered_tests(visit_id);

-- 10. PAYMENTS (CASH & TRANSFER)
create table if not exists payments (
    id uuid primary key default gen_random_uuid(),
    receipt_number text unique not null,
    visit_id uuid not null references patient_visits(id) on delete restrict,
    patient_id uuid not null references patients(id) on delete restrict,
    amount numeric(14,2) not null check (amount > 0),
    payment_method text not null check (payment_method in ('Cash', 'Transfer')),
    receiving_staff_id uuid not null references staff_profiles(id),
    business_date date not null default current_date,
    notes text,
    is_cancelled boolean not null default false,
    cancelled_reason text,
    cancelled_by uuid references staff_profiles(id),
    created_at timestamptz not null default now()
);

create index if not exists idx_payments_visit on payments(visit_id);
create index if not exists idx_payments_staff on payments(receiving_staff_id);
create index if not exists idx_payments_date on payments(business_date);

-- 11. TRANSFER VERIFICATIONS (SUPERUSER ONLY)
create table if not exists transfer_verifications (
    id uuid primary key default gen_random_uuid(),
    payment_id uuid unique not null references payments(id) on delete cascade,
    status text not null check (status in ('pending', 'verified', 'discrepancy')) default 'pending',
    verified_by uuid references staff_profiles(id),
    verified_at timestamptz,
    bank_reference text,
    notes text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_transfer_status on transfer_verifications(status);

-- 12. DAILY CLOSINGS (ONE OFFICIAL SUBMISSION PER STAFF PER BUSINESS DAY)
create table if not exists daily_closings (
    id uuid primary key default gen_random_uuid(),
    staff_id uuid not null references staff_profiles(id),
    business_date date not null default current_date,
    physical_cash_submitted numeric(14,2) not null check (physical_cash_submitted >= 0),
    expected_cash numeric(14,2) not null default 0.00,
    cash_discrepancy numeric(14,2) not null default 0.00,
    status text not null check (status in ('submitted', 'approved', 'investigating', 'corrected')) default 'submitted',
    reviewed_by uuid references staff_profiles(id),
    reviewed_at timestamptz,
    review_notes text,
    submitted_at timestamptz not null default now(),
    constraint unique_staff_closing_per_day unique (staff_id, business_date)
);

create index if not exists idx_closing_staff_date on daily_closings(staff_id, business_date);

-- 13. CLOSING CORRECTIONS (SUPERUSER AUTHORIZED ONLY)
create table if not exists closing_corrections (
    id uuid primary key default gen_random_uuid(),
    closing_id uuid not null references daily_closings(id) on delete cascade,
    previous_cash_submitted numeric(14,2) not null,
    new_cash_submitted numeric(14,2) not null,
    reason text not null,
    authorized_by uuid not null references staff_profiles(id),
    authorized_at timestamptz not null default now()
);

-- 14. TEST RESULTS & CLINICAL APPROVALS
create table if not exists test_results (
    id uuid primary key default gen_random_uuid(),
    ordered_test_id uuid unique not null references ordered_tests(id) on delete cascade,
    visit_id uuid not null references patient_visits(id) on delete cascade,
    patient_id uuid not null references patients(id) on delete restrict,
    result_value text,
    reference_range_used text,
    unit text,
    clinical_notes text,
    status text not null check (status in ('draft', 'submitted_for_review', 'approved', 'released', 'rejected')) default 'draft',
    performed_by uuid not null references staff_profiles(id),
    reviewed_by uuid references staff_profiles(id),
    approved_at timestamptz,
    released_by uuid references staff_profiles(id),
    released_at timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_results_visit on test_results(visit_id);
create index if not exists idx_results_status on test_results(status);

-- 15. RESULT REVISIONS (PRESERVING AUDIT TRAIL OF AMENDMENTS)
create table if not exists result_revisions (
    id uuid primary key default gen_random_uuid(),
    test_result_id uuid not null references test_results(id) on delete cascade,
    revision_number integer not null,
    previous_value text,
    new_value text,
    reason_for_amendment text not null,
    amended_by uuid not null references staff_profiles(id),
    created_at timestamptz not null default now()
);

-- 16. HISTORICAL IMPORT BATCHES
create table if not exists import_batches (
    id uuid primary key default gen_random_uuid(),
    file_name text not null,
    file_hash text,
    total_records_extracted integer not null default 0,
    imported_count integer not null default 0,
    updated_count integer not null default 0,
    skipped_count integer not null default 0,
    rejected_count integer not null default 0,
    ambiguous_count integer not null default 0,
    status text not null check (status in ('analyzed', 'partially_imported', 'completed', 'failed')) default 'analyzed',
    summary_log jsonb,
    imported_by uuid not null references staff_profiles(id),
    created_at timestamptz not null default now()
);

-- ==============================================================================
-- ROW LEVEL SECURITY (RLS) POLICIES
-- ==============================================================================
alter table lab_settings enable row level security;
alter table staff_profiles enable row level security;
alter table audit_logs enable row level security;
alter table patients enable row level security;
alter table patient_visits enable row level security;
alter table lab_tests enable row level security;
alter table test_price_history enable row level security;
alter table ordered_tests enable row level security;
alter table payments enable row level security;
alter table transfer_verifications enable row level security;
alter table daily_closings enable row level security;
alter table closing_corrections enable row level security;
alter table test_results enable row level security;
alter table result_revisions enable row level security;
alter table import_batches enable row level security;

-- Function to check if current authenticated user is superuser
create or replace function is_superuser()
returns boolean as $$
begin
    return exists (
        select 1 from staff_profiles
        where auth_user_id = auth.uid() and role = 'superuser' and is_active = true
    );
end;
$$ language plpgsql security definer;

-- Lab Settings: Anyone authenticated can read; only superuser can update
create policy "Allow read settings" on lab_settings
    for select to authenticated using (true);

create policy "Allow superuser update settings" on lab_settings
    for all to authenticated using (is_superuser());

-- Staff Profiles: Staff can read all active staff profiles; only superuser can insert/update
create policy "Allow read staff" on staff_profiles
    for select to authenticated using (true);

create policy "Allow superuser manage staff" on staff_profiles
    for all to authenticated using (is_superuser());

-- Patients: All authenticated staff can select & insert/update permitted details
create policy "Allow staff manage patients" on patients
    for all to authenticated using (true);

-- Patient Visits: All authenticated staff can select & insert/update
create policy "Allow staff manage visits" on patient_visits
    for all to authenticated using (true);

-- Lab Tests: Everyone can select active tests; only superuser can manage catalogue and prices
create policy "Allow staff view active tests" on lab_tests
    for select to authenticated using (is_active = true or is_superuser());

create policy "Allow superuser manage tests" on lab_tests
    for all to authenticated using (is_superuser());

-- Ordered Tests: Staff can view and create orders for visits
create policy "Allow staff manage ordered tests" on ordered_tests
    for all to authenticated using (true);

-- Payments: Staff can insert their own received payments; superusers can view all
create policy "Allow staff insert payments" on payments
    for insert to authenticated with check (
        receiving_staff_id = (select id from staff_profiles where auth_user_id = auth.uid())
    );

create policy "Allow staff view own payments or superuser view all" on payments
    for select to authenticated using (
        receiving_staff_id = (select id from staff_profiles where auth_user_id = auth.uid())
        or is_superuser()
    );

-- Transfer Verifications: Read & write restricted to superusers only!
create policy "Superuser only transfer verifications" on transfer_verifications
    for all to authenticated using (is_superuser());

-- Daily Closings: Normal staff can ONLY insert/view their own; Superusers can view all & review
create policy "Staff manage own daily closing" on daily_closings
    for select to authenticated using (
        staff_id = (select id from staff_profiles where auth_user_id = auth.uid())
        or is_superuser()
    );

create policy "Staff submit own closing" on daily_closings
    for insert to authenticated with check (
        staff_id = (select id from staff_profiles where auth_user_id = auth.uid())
    );

create policy "Superuser review closing" on daily_closings
    for update to authenticated using (is_superuser());

-- Test Results: Authorized staff can view/edit drafts; reviewer can approve; superuser can oversee
create policy "Staff view and insert results" on test_results
    for select to authenticated using (true);

create policy "Staff manage results" on test_results
    for all to authenticated using (
        exists (
            select 1 from staff_profiles
            where auth_user_id = auth.uid() and (can_enter_results = true or can_review_results = true or role = 'superuser')
        )
    );

-- Audit logs: Superusers only
create policy "Superuser view audit logs" on audit_logs
    for select to authenticated using (is_superuser());

create policy "Authenticated insert audit logs" on audit_logs
    for insert to authenticated with check (true);
